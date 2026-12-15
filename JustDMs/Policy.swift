import Foundation

/// Decides what a URL is allowed to do. `guard.js` mirrors these rules for
/// in-page (single-page-app) navigation, so change both together.
enum Policy {
    static let inbox = URL(string: "https://www.instagram.com/direct/inbox/")!

    enum Destination: Equatable {
        case allowed            // DMs, login, 2FA, security checks
        case media(code: String) // a single reel or post
        case blocked            // any other part of Instagram
        case external(URL)      // a website outside Instagram
    }

    private static let allowedPrefixes = [
        "/direct", "/accounts/login", "/accounts/onetap", "/accounts/password",
        "/accounts/suspended", "/accounts/logout", "/challenge", "/auth_platform",
        "/two_factor", "/consent", "/terms/unblock",
    ]

    static func classify(_ url: URL) -> Destination {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host?.lowercased() else { return .blocked }

        // Links people send in chat are wrapped in Instagram's redirector.
        if host == "l.instagram.com" {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            guard let raw = items?.first(where: { $0.name == "u" })?.value,
                  let target = URL(string: raw) else { return .blocked }
            if case .external = classify(target) { return .external(target) }
            return classify(target)
        }

        guard host == "instagram.com" || host == "www.instagram.com" else {
            return .external(url)
        }

        let path = url.path
        if allowedPrefixes.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) {
            return .allowed
        }
        if let code = mediaCode(path: path) { return .media(code: code) }
        return .blocked
    }

    /// Matches /reel/X, /reels/X, /p/X, /tv/X, optionally prefixed by a username.
    static func mediaCode(path: String) -> String? {
        let pattern = #"^(?:/[A-Za-z0-9._]+)?/(?:reel|reels|p|tv)/([A-Za-z0-9_-]+)/?$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: path, range: NSRange(path.startIndex..., in: path)),
              let range = Range(match.range(at: 1), in: path) else { return nil }
        let code = String(path[range])
        // /reels/audio/... and friends are feeds, not a single reel.
        return ["audio", "videos", "trending"].contains(code) ? nil : code
    }
}
