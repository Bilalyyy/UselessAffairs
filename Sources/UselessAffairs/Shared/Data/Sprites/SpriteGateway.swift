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
    case outputLimitReached
}

struct SpriteGateway: Sendable {
    private struct Discovery: Decodable {
        struct Connector: Decodable {
            struct ProviderInfo: Decodable {
                let base_api_url: String?
                let auth_method: String?
                let auth_header_prefix: String?
            }

            struct Policy: Decodable {
                let allowed_endpoints: [String]?
            }

            let provider: String?
            let display_name: String?
            let upstream_host: String?
            let provider_info: ProviderInfo?
            let access_policy: Policy?

            // A custom connector's display name alone cannot establish its destination.
            var isOpenRouterAPI: Bool {
                guard provider == "custom_api", display_name == "openrouter",
                      upstream_host == "openrouter.ai", let info = provider_info,
                      let base = info.base_api_url else { return false }
                return (base == "https://openrouter.ai" || base == "https://openrouter.ai/")
                    && info.auth_method == "header" && info.auth_header_prefix == "Bearer"
                    && access_policy?.allowed_endpoints == [SpriteGateway.chatPath]
            }

            let base_api_url: String?

            var isBufferAPI: Bool {
                guard provider == "custom_api", upstream_host == "api.buffer.com",
                      let info = provider_info, info.auth_method == "header",
                      info.auth_header_prefix == "Bearer",
                      let base = info.base_api_url, base == base_api_url else { return false }
                return base == "https://api.buffer.com" || base == "https://api.buffer.com/"
            }

            let gateway_base_url: String
            let usage_snippet: String?
        }
        let match: String
        let connector: Connector?
    }

    private static let chatPath = "/api/v1/chat/completions"
    let endpoint: String
    let provider: Provider

    enum Provider: String { case openrouter, tavily, buffer, tigris }

    init(discovery: String, provider: Provider = .openrouter) throws {
        self.provider = provider
        guard discovery.utf8.count <= 65_536,
              let result = try? JSONDecoder().decode(Discovery.self, from: Data(discovery.utf8)),
              result.match == "connected", let connector = result.connector,
              connector.provider == nil || connector.provider == provider.rawValue
                || (provider == .openrouter && connector.isOpenRouterAPI)
                || (provider == .buffer && connector.isBufferAPI) else {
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
              url.percentEncodedPath.wholeMatch(of: /[A-Za-z0-9_\/.~-]+/) != nil,
              !url.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else {
            throw ConnectorError.unsupportedGateway
        }

        let root = base.hasSuffix("/") ? String(base.dropLast()) : base
        let customPath = "/v1/gateway/custom_api/"
        if provider == .tigris {
            guard connector.provider == "tigris",
                  url.path.wholeMatch(of: /\/v1\/gateway\/tigris\/[A-Za-z0-9_-]+\/?/) != nil else {
                throw ConnectorError.unsupportedGateway
            }
            endpoint = root
            return
        }
        if provider == .buffer {
            guard connector.isBufferAPI, url.path.hasPrefix(customPath),
                  url.path.dropFirst(customPath.count).wholeMatch(of: /[a-zA-Z0-9_-]+\/?/) != nil else {
                throw ConnectorError.unsupportedGateway
            }
            endpoint = root
            return
        }
        if url.path.hasPrefix(customPath) || connector.provider == "custom_api" {
            guard connector.isOpenRouterAPI, url.path.hasPrefix(customPath),
                  url.path.count > customPath.count else {
                throw ConnectorError.unsupportedGateway
            }
            endpoint = root + Self.chatPath
            return
        }
        guard connector.provider == provider.rawValue || url.path.split(separator: "/").contains(Substring(provider.rawValue)) else {
            throw ConnectorError.unsupportedGateway
        }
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
        try Self.validateFreeID(model)
    }

    static func validateFreeID(_ model: String) throws {
        guard model.utf8.count <= 160,
              model.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9_.-]*\/[A-Za-z0-9][A-Za-z0-9_.-]*:free/) != nil else {
            throw ConnectorError.freeModelRequired
        }
    }
}

extension ConnectorError: ModelRequestFailure {
    var permitsFallback: Bool {
        switch self {
        case .gatewayStatus(404), .gatewayStatus(408), .gatewayStatus(429), .gatewayStatus(500...599),
             .transportFailure, .invalidResponse, .invalidToolCall, .outputLimitReached:
            true
        default: false
        }
    }
}
