import Foundation

struct TavilySearch: WebSearch {
    private let gateway: SpriteGateway
    private let transport: SpriteTransport

    init(discovery: String, transport: SpriteTransport) throws {
        gateway = try SpriteGateway(discovery: discovery, provider: .tavily)
        self.transport = transport
    }

    private struct Usage: Decodable {
        struct Account: Decodable {
            let plan_limit: Int
            let plan_usage: Int
        }
        struct Key: Decodable {
            let limit: Int?
            let usage: Int
        }
        let account: Account
        let key: Key
    }

    func quota(timeout: Duration) async throws -> SearchQuota {
        let data = try await transport.usage(for: gateway, timeout: min(timeout, .seconds(10)))
        guard let usage = try? JSONDecoder().decode(Usage.self, from: data) else {
            throw ConnectorError.invalidResponse
        }
        return try SearchQuota(
            limit: usage.account.plan_limit, used: usage.account.plan_usage,
            keyLimit: usage.key.limit, keyUsed: usage.key.usage
        )
    }

    private struct Response: Decodable {
        struct Result: Decodable {
            let url: String
            let content: String
        }
        let results: [Result]
    }

    func search(_ query: String, timeout: Duration) async throws -> SearchEvidence {
        let body = try Self.requestBody(query)
        let data = try await transport.post(body, to: gateway, timeout: min(timeout, .seconds(15)))
        guard let response = try? JSONDecoder().decode(Response.self, from: data),
              response.results.count <= 2 else { throw ConnectorError.invalidResponse }
        let sources = response.results.compactMap { result -> SearchSource? in
            let text = result.content.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let excerpt = String(decoding: text.utf8.prefix(356), as: UTF8.self)
            let source = SearchSource(url: result.url, excerpt: excerpt)
            return source.isValid ? source : nil
        }
        return SearchEvidence(retrievedAt: Date(), sources: sources)
    }

    static func requestBody(_ query: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "query": query, "search_depth": "basic", "max_results": 2, "auto_parameters": false,
            "include_answer": false, "include_raw_content": false, "include_images": false
        ] as [String: Any])
    }
}
