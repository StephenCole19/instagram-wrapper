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
        VStack(spacing: 0) {
            HStack {
                Button(action: close) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .glassCircle()
                }
                .accessibilityLabel("Back to messages")
                .padding(.vertical, 4)
                Spacer()
            }
            .padding(.horizontal, 16)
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
        }
        .background(.black)
        .preferredColorScheme(.dark)
    }
}

private extension View {
    /// The round frosted button Instagram uses for Back: Liquid Glass on iOS 26, blur before.
    @ViewBuilder func glassCircle() -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular.interactive(), in: .circle)
        } else {
            background(.ultraThinMaterial, in: Circle())
        }
    }
}
