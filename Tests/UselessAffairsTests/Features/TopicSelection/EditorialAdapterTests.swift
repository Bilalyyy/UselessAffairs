import AsyncHTTPClient
import Foundation
import NIOHTTP1
import Testing
@testable import UselessAffairs

struct EditorialAdapterTests {
    private func desk(model: String = "test/model:free", arguments: String) throws -> OpenRouterEditorialDesk {
        let gateway = try SpriteGateway(discovery: """
        {"match":"connected","connector":{"provider":"openrouter","gateway_base_url":"http://sprite.internal/v1/gateway/openrouter/test"}}
        """)
        let transport = SpriteTransport { request, timeout in
            #expect(request.url == gateway.endpoint)
            #expect(request.headers.first(name: "Authorization") == nil)
            #expect(timeout == .seconds(120))
            let call: [String: Any] = ["type": "function", "function": ["name": "verify", "arguments": arguments]]
            let choice: [String: Any] = ["finish_reason": "tool_calls", "message": ["tool_calls": [call]]]
            return (200, try JSONSerialization.data(withJSONObject: [
                "choices": [choice], "usage": ["cost": 0, "total_tokens": 500]
            ] as [String: Any]))
        }
        return try OpenRouterEditorialDesk(model: model, gateway: gateway, transport: transport)
    }

    @Test func restrictsModelAndChecksStructuredResponse() async throws {
        #expect(throws: ConnectorError.freeModelRequired) { try desk(model: "test/paid", arguments: "{}") }
        var edition = TopicEdition(day: 21000)
        edition.topics = [.init(question: "Should umbrellas retire?", subject: "umbrellas", domain: "weather",
                                method: "comparison", angle: "pension", query: "umbrella lifespan")]
        let valid = try desk(arguments: #"{"items":[{"id":0,"source":0,"reason":"No public source."}]}"#)
        let result = try await valid.verify(edition, ids: [0])
        #expect(result.first?.source == 0)
        let invalid = try desk(arguments: #"{"items":[{"id":0,"source":1,"reason":"OK","url":"unexpected"}]}"#)
        await #expect(throws: ConnectorError.invalidToolCall) { try await invalid.verify(edition, ids: [0]) }
    }
}
