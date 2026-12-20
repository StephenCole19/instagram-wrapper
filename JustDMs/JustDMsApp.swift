import AVFoundation
import SwiftUI

@main
struct JustDMsApp: App {
    init() {
        // Play reel audio even when the ringer switch is on silent, like Instagram does.
        try? AVAudioSession.sharedInstance().setCategory(.playback)
    }

    var body: some Scene {
        WindowGroup { RootView() }
    }
}

struct RootView: View {
    @StateObject private var browser = Browser()

    var body: some View {
        WebView(webView: browser.webView)
            .ignoresSafeArea(.container, edges: .bottom)
            .background(Color(.instagramBackground))
            .fullScreenCover(item: $browser.media) { item in
                MediaViewer(item: item) { browser.media = nil }
            }
            .alert("Log out of Instagram?", isPresented: $browser.askLogout) {
                Button("Log out", role: .destructive) { browser.logOut() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This signs out every account in this app.")
            }
    }
}

struct MediaViewer: View {
    @StateObject private var browser: Browser
    let close: () -> Void

    init(item: MediaItem, close: @escaping () -> Void) {
        _browser = StateObject(wrappedValue: Browser(url: item.url, lockedCode: item.code))
        self.close = close
    }

    var body: some View {
        // Instagram's own header and back arrow are used; guard.js routes the arrow to close().
        WebView(webView: browser.webView)
            .ignoresSafeArea(.container, edges: .bottom)
            // Back-swipe from the left edge, like a navigation stack. Only the
            // edge, so swiping through a post's photos still works.
            .overlay(alignment: .leading) {
                Color.clear
                    .frame(width: 20)
                    .contentShape(Rectangle())
                    .gesture(DragGesture().onEnded { if $0.translation.width > 60 { close() } })
            }
            .background(Color(.instagramBackground))
            .onAppear { browser.onClose = close }
    }
}
