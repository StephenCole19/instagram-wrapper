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
            .fullScreenCover(item: $browser.media) { item in
                MediaViewer(item: item) { browser.media = nil }
            }
            .alert("Log out of Instagram?", isPresented: $browser.askLogout) {
                Button("Log out", role: .destructive) { browser.logOut() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This signs out every account in Just DMs.")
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
        VStack(spacing: 0) {
            HStack {
                Button(action: close) {
                    Label("Back to messages", systemImage: "chevron.left")
                        .font(.body.weight(.medium))
                        .padding(.vertical, 10)
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            WebView(webView: browser.webView)
                .ignoresSafeArea(.container, edges: .bottom)
        }
        .background(.black)
        .preferredColorScheme(.dark)
    }
}
