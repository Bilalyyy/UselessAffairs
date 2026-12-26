import Foundation

// Errors must never include discovery output, gateway URLs or provider payloads.
enum OpenRouterError: Error, Equatable {
    case connectorUnavailable
    case unsupportedGateway
    case freeModelRequired
    case requestTooLarge
    case transportFailure
    case gatewayStatus(Int)
    case invalidResponse
    case invalidToolCall
}

struct SpriteOpenRouterConnector: Sendable {
    private struct Discovery: Decodable {
        struct Connector: Decodable {
            let provider: String?
            let gateway_base_url: String
            let usage_snippet: String?
        }
        let match: String
        let connector: Connector?
    }

    let endpoint: String

    init(discovery: String) throws {
        guard discovery.utf8.count <= 65_536,
              let result = try? JSONDecoder().decode(Discovery.self, from: Data(discovery.utf8)),
              result.match == "connected", let connector = result.connector,
              connector.provider == nil || connector.provider == "openrouter" else {
            throw OpenRouterError.connectorUnavailable
        }

        // Accept only the Sprite's internal gateway. Treat the usage example as
        // untrusted text: never execute it or borrow headers or hosts from it.
        let base = connector.gateway_base_url
        guard let url = URLComponents(string: base),
              let scheme = url.scheme, ["http", "https"].contains(scheme),
              url.host == "sprite.internal", url.port == nil,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              base == "\(scheme)://sprite.internal\(url.percentEncodedPath)",
              url.path.hasPrefix("/v1/gateway/"), url.path.count > "/v1/gateway/".count,
              !url.path.contains("//"),
              connector.provider == "openrouter" || url.path.split(separator: "/").contains("openrouter"),
              url.percentEncodedPath.wholeMatch(of: /[A-Za-z0-9_\/.~-]+/) != nil,
              !url.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else {
            throw OpenRouterError.unsupportedGateway
        }

        let root = base.hasSuffix("/") ? String(base.dropLast()) : base
        let suffix = root.hasSuffix("/api/v1") ? "/chat/completions" : "/api/v1/chat/completions"
        if let example = connector.usage_snippet, example.contains("/chat/completions"),
           !example.contains("/api/v1/chat/completions") {
            endpoint = root + "/chat/completions"
        } else {
            endpoint = root + suffix
        }
    }
}
