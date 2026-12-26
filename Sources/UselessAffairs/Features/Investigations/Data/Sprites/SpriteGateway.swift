import Foundation

// Errors must never include discovery output, gateway URLs or provider payloads.
enum ConnectorError: Error, Equatable {
    case connectorUnavailable
    case unsupportedGateway
    case freeModelRequired
    case requestTooLarge
    case transportFailure
    case gatewayStatus(Int)
    case invalidResponse
    case invalidToolCall
}

struct SpriteGateway: Sendable {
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
    let provider: Provider

    enum Provider: String { case openrouter, tavily }

    init(discovery: String, provider: Provider = .openrouter) throws {
        self.provider = provider
        guard discovery.utf8.count <= 65_536,
              let result = try? JSONDecoder().decode(Discovery.self, from: Data(discovery.utf8)),
              result.match == "connected", let connector = result.connector,
              connector.provider == nil || connector.provider == provider.rawValue else {
            throw ConnectorError.connectorUnavailable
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
              connector.provider == provider.rawValue || url.path.split(separator: "/").contains(Substring(provider.rawValue)),
              url.percentEncodedPath.wholeMatch(of: /[A-Za-z0-9_\/.~-]+/) != nil,
              !url.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else {
            throw ConnectorError.unsupportedGateway
        }

        let root = base.hasSuffix("/") ? String(base.dropLast()) : base
        if provider == .tavily {
            endpoint = root + "/search"
            return
        }
        let suffix = root.hasSuffix("/api/v1") ? "/chat/completions" : "/api/v1/chat/completions"
        if let example = connector.usage_snippet, example.contains("/chat/completions"),
           !example.contains("/api/v1/chat/completions") {
            endpoint = root + "/chat/completions"
        } else {
            endpoint = root + suffix
        }
    }
}

extension SpriteGateway {
    func validateFreeModel(_ model: String) throws {
        guard provider == .openrouter else { throw ConnectorError.connectorUnavailable }
        guard model.utf8.count <= 160,
              model.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9_.-]*\/[A-Za-z0-9][A-Za-z0-9_.-]*:free/) != nil else {
            throw ConnectorError.freeModelRequired
        }
    }
}
