import SwiftUI
import WebKit

struct MediaItem: Identifiable {
    let id = UUID()
    let url: URL
    let code: String
}

/// Owns one WKWebView. With `lockedCode == nil` it is the DM view; otherwise it
/// is a viewer that can only ever show that one reel or post.
final class Browser: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    @Published var media: MediaItem?
    @Published var askLogout = false
    /// DM view only: the inbox/chat read off the hidden page by native.js.
    @Published var page = PageState()
    /// Viewer only: called when the page's own back arrow is tapped.
    var onClose: (() -> Void)?

    let webView: WKWebView
    private let lockedCode: String?
    private var lastAllowed = Policy.inbox
    private var urlObservation: NSKeyValueObservation?

    init(url: URL = Policy.inbox, lockedCode: String? = nil) {
        self.lockedCode = lockedCode

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default() // shared, so one login covers both views
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.applicationNameForUserAgent = "Version/26.0 Mobile/15E148 Safari/604.1"

        let guardURL = Bundle.main.url(forResource: "guard", withExtension: "js")!
        // Shortcodes are restricted to [A-Za-z0-9_-] by Policy, so this is safe to inline.
        let locked = lockedCode.map { "\"\($0)\"" } ?? "null"
        let cssURL = Bundle.main.url(forResource: "app", withExtension: "css")!
        let css = String(data: try! JSONEncoder().encode(String(contentsOf: cssURL, encoding: .utf8)), encoding: .utf8)!
        let source = "const LOCKED_CODE = \(locked), APP_CSS = \(css);\n" + (try! String(contentsOf: guardURL, encoding: .utf8))
        config.userContentController.addUserScript(
            WKUserScript(source: "{\(source)}", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        if lockedCode == nil {
            let native = try! String(contentsOf: Bundle.main.url(forResource: "native", withExtension: "js")!, encoding: .utf8)
            config.userContentController.addUserScript(
                WKUserScript(source: native, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }

        webView = AppWebView(frame: .zero, configuration: config)
        super.init()

        config.userContentController.add(WeakHandler(self), name: "route")
        config.userContentController.add(WeakHandler(self), name: "close")
        config.userContentController.add(WeakHandler(self), name: "native")
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsLinkPreview = false
        // Show Instagram's background while a page loads, not a white flash in dark mode.
        webView.isOpaque = false
        webView.backgroundColor = .instagramBackground
        webView.allowsBackForwardNavigationGestures = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        if lockedCode != nil {
            webView.scrollView.isScrollEnabled = false
            webView.scrollView.bounces = false
        }
        #if DEBUG
        webView.isInspectable = true // Safari > Develop > Simulator
        #endif

        // Backstop for any URL change that got past both the delegate and guard.js.
        urlObservation = webView.observe(\.url, options: [.new]) { [weak self] webView, _ in
            DispatchQueue.main.async {
                guard let self, let url = webView.url else { return }
                if self.permits(url) {
                    if self.lockedCode == nil { self.lastAllowed = url }
                } else if url.scheme == "https" {
                    self.handleDisallowed(url)
                    self.reset()
                }
            }
        }

        webView.load(URLRequest(url: url))
    }

    private func permits(_ url: URL) -> Bool {
        switch (Policy.classify(url), lockedCode) {
        case (.allowed, nil): return true
        case (.media(let code), let locked?): return code == locked
        default: return false
        }
    }

    private func reset() {
        if let code = lockedCode {
            webView.load(URLRequest(url: URL(string: "https://www.instagram.com/reel/\(code)/")!))
        } else {
            // Return to a DM page, never a login/captcha page: those redirect to the
            // (blocked) home feed when they finish, which would loop forever.
            webView.load(URLRequest(url: lastAllowed.path.hasPrefix("/direct") ? lastAllowed : Policy.inbox))
        }
    }

    private func handleDisallowed(_ url: URL) {
        guard lockedCode == nil else { return }
        switch Policy.classify(url) {
        case .media(let code):
            if media == nil { media = MediaItem(url: url, code: code) }
        case .external(let target):
            UIApplication.shared.open(target)
        case .blocked:
            // Instagram's back arrow on the inbox goes to the (blocked) home feed; reuse it as Log out.
            if url.path == "/" && lastAllowed.path.hasPrefix("/direct/inbox") { askLogout = true }
        case .allowed:
            break
        }
    }

    /// Signs out every account by wiping the shared cookie store, then shows the login page.
    func logOut() {
        let store = WKWebsiteDataStore.default()
        store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) { [weak self] in
            guard let self else { return }
            self.lastAllowed = Policy.inbox
            self.webView.load(URLRequest(url: Policy.inbox))
        }
    }

    fileprivate func received(page json: String) {
        guard let state = try? JSONDecoder().decode(PageState.self, from: Data(json.utf8)) else { return }
        if state != page { page = state }
    }

    // Native actions, performed on the hidden page by native.js.
    private func run(_ js: String, _ args: [String: Any] = [:]) {
        webView.callAsyncJavaScript(js, arguments: args, in: nil, in: .page) { _ in }
    }

    func openThread(index: Int, title: String) {
        page.path = "/direct/t/" // show the chat (loading) right away; the page catches up
        page.chat = nil
        run("return window.justdms?.openThread(index, title)", ["index": index, "title": title])
    }

    func closeThread() {
        page.path = "/direct/inbox/"
        run("window.justdms?.back()")
    }

    func send(_ text: String) { run("return await window.justdms?.send(text)", ["text": text]) }
    func tap(_ item: PageState.Item) { run("return window.justdms?.tap(id)", ["id": item.id]) }

    fileprivate func routeBlocked(_ url: URL) {
        handleDisallowed(url)
        // Instagram's router may already have rendered the blocked page, even
        // though the URL never changed. Reload the DM screen we were on.
        if lockedCode == nil { reset() }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { return decisionHandler(.cancel) }
        // Iframes (captchas, embeds) are fine; only the top-level page is policed.
        if let frame = action.targetFrame, !frame.isMainFrame { return decisionHandler(.allow) }
        if permits(url) { return decisionHandler(.allow) }

        decisionHandler(.cancel)
        let tapped = action.navigationType == .linkActivated
        if case .external = Policy.classify(url), !tapped { return }
        handleDisallowed(url)
        // e.g. Instagram sending us to the home feed right after login.
        if lockedCode == nil, case .blocked = Policy.classify(url) { reset() }
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url {
            if permits(url) { webView.load(action.request) } else { handleDisallowed(url) }
        }
        return nil
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        reset()
    }
}

/// WKUserContentController retains its handlers; this avoids leaking each viewer.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var browser: Browser?
    init(_ browser: Browser) { self.browser = browser }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame else { return }
        if message.name == "close" { browser?.onClose?(); return }
        if message.name == "native", let json = message.body as? String { browser?.received(page: json); return }
        guard let string = message.body as? String, let url = URL(string: string) else { return }
        browser?.routeBlocked(url)
    }
}

extension UIColor {
    /// The page's own background (--ig-primary-background), so the status bar area matches it.
    static let instagramBackground = UIColor {
        $0.userInterfaceStyle == .dark ? UIColor(red: 12 / 255, green: 16 / 255, blue: 20 / 255, alpha: 1) : .white
    }
}

/// Drops Safari's "∧ ∨ ✓" bar above the keyboard, which native chat apps don't have.
private final class AppWebView: WKWebView {
    override var inputAccessoryView: UIView? { nil }
}

struct WebView: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
