import Foundation

/// Where the Mac lives, as far as this iPhone is concerned.
///
/// It is a `tailscale serve` address (`https://<mac>.<tailnet>.ts.net:8444`), which matters
/// for two reasons: the certificate is a real one issued for that name, so no App Transport
/// Security exception and no certificate pinning games are needed; and the address is only
/// resolvable and only reachable from inside Anthony's own tailnet, which is the outer wall
/// the device token sits behind.
public struct DaemonEndpoint: Codable, Sendable, Equatable {

    /// Set up in Phase 2 by `scripts/serve-phone.sh`. Editable in the app because the
    /// hostname would change if the Mac were ever renamed, and a hard-coded address with
    /// no way to correct it is a dead app rather than a broken setting.
    public static let `default` = DaemonEndpoint(
        baseURL: URL(string: "https://anthonys-macbook-pro.tailb0b3c2.ts.net:8444")!
    )

    public let baseURL: URL

    public init(baseURL: URL) {
        self.baseURL = baseURL
    }

    /// Accepts what a person would actually type — with or without the scheme, with or
    /// without a trailing slash — and refuses what cannot work.
    public init?(text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard var components = URLComponents(string: withScheme),
              let host = components.host, !host.isEmpty
        else { return nil }
        // Plain http would send the device token in clear text across the tailnet. The
        // tailnet is encrypted, but the token would also then be readable by anything that
        // terminates the connection; https costs nothing here because tailscale serve
        // already holds a valid certificate for this name.
        guard components.scheme == "https" else { return nil }
        components.path = ""
        components.query = nil
        components.fragment = nil
        guard let url = components.url else { return nil }
        self.baseURL = url
    }

    public var displayText: String {
        var text = baseURL.absoluteString
        while text.hasSuffix("/") { text.removeLast() }
        return text
    }

    /// A path only. **`appendingPathComponent` percent-escapes everything it is given**, so
    /// a `?` handed to this method becomes `%3F` and the daemon answers 404 — verified
    /// against the live daemon: `GET /api/history?limit=5` → 200, `GET /api/history%3Flimit=5`
    /// → 404. Anything with a query string must use `url(path:query:)`.
    public func url(path: String) -> URL {
        baseURL.appendingPathComponent(path.hasPrefix("/") ? String(path.dropFirst()) : path)
    }

    /// A path plus query items, built through `URLComponents` so `?` and `=` survive as
    /// syntax rather than being escaped into the path.
    ///
    /// Never put anything private in here: `docs/CONTRACTS.md` — "Tokens NEVER appear in
    /// URLs or logs" — and a URL is the one part of a request that ends up in logs, in
    /// history and in screen recordings.
    public func url(path: String, query: [String: String]) -> URL {
        let base = url(path: path)
        guard !query.isEmpty,
              var components = URLComponents(url: base, resolvingAgainstBaseURL: false)
        else { return base }
        components.queryItems = query.sorted { $0.key < $1.key }
            .map { URLQueryItem(name: $0.key, value: $0.value) }
        return components.url ?? base
    }

    public var dictateURL: URL { url(path: "api/dictate") }
    public var pairingClaimURL: URL { url(path: "api/pairing/claim") }
    public var repolishURL: URL { url(path: "api/repolish") }
    public var lastDictationURL: URL { url(path: "api/history/last") }
}
