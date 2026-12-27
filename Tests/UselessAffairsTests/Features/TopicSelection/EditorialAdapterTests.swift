import AsyncHTTPClient
import Foundation
import NIOHTTP1
import Testing
@testable import UselessAffairs

struct EditorialAdapterTests {
    private func desk(model: String = "test/model:free", action: String = "verify", arguments: String) throws -> OpenRouterEditorialDesk {
        let gateway = try SpriteGateway(discovery: """
        {"match":"connected","connector":{"provider":"openrouter","gateway_base_url":"http://sprite.internal/v1/gateway/openrouter/test"}}
        """)
        let transport = SpriteTransport { request, timeout in
            #expect(request.url == gateway.endpoint)
            #expect(request.headers.first(name: "Authorization") == nil)
            #expect(timeout == .seconds(120))
            let call: [String: Any] = ["type": "function", "function": ["name": action, "arguments": arguments]]
            let choice: [String: Any] = ["finish_reason": "tool_calls", "message": ["tool_calls": [call]]]
            return (200, try JSONSerialization.data(withJSONObject: [
                "choices": [choice], "usage": ["cost": 0, "total_tokens": 500]
            ] as [String: Any]))
        }
        return try OpenRouterEditorialDesk(model: model, gateway: gateway, transport: transport)
    }

    @Test func newBallotsCarryArgumentsAndUseNamedMarks() async throws {
        let batch = (0..<8).map { id in
            ["question": "Should umbrellas retire?", "subject": "umbrellas", "domain": "weather",
             "method": "comparison", "angle": "pension", "query": "umbrella lifespan",
             "thesis": "Exposure to storms warrants early retirement.",
             "antithesis": "The closed season already counts as leave.",
             "fictionalExhibit": id == 0 ? "The canopy requests a dry pension." : ""]
        }
        let data = try JSONSerialization.data(withJSONObject: ["items": batch])
        let generator = try desk(action: "propose", arguments: String(decoding: data, as: UTF8.self))
        let proposals = try await generator.propose(day: 21_000, avoid: [])
        #expect(proposals.count == 8)
        try proposals[0].validate()
        #expect(proposals[0].debate?.antithesis == "The closed season already counts as leave.")
        #expect(proposals[0].fictionalExhibit != nil)
        #expect(proposals[1].fictionalExhibit == nil)
        let assessor = try desk(action: "assess", arguments: """
        {"items":[{"id":0,"safe":true,"duplicate":false,"decree":8,"appeal":9,"feasibility":12,
        "originality":16,"comedy":14,"uselessness":24,"reason":"A matter of public indifference."}]}
        """)
        let reviews = try await assessor.review([proposals[0]], precedents: [[]])
        #expect(reviews.first?.scores == [24, 14, 16, 12, 8, 9])
    }

    @Test func fullReviewFitsByReducingOnlyArchiveContext() async throws {
        let candidate = Topic(
            question: String(repeating: "q", count: 200), subject: "Clouds", domain: "Weather",
            method: "survey", angle: "liability", query: String(repeating: "x", count: 160),
            debate: Debate(thesis: String(repeating: "a", count: 160), antithesis: String(repeating: "b", count: 160)),
            fictionalExhibit: String(repeating: "f", count: 160)
        )
        try candidate.validate()
        let rows = (0..<8).map { id in
            """
            {"id":\(id),"safe":true,"duplicate":false,"decree":8,"appeal":9,"feasibility":12,
            "originality":16,"comedy":14,"uselessness":24,"reason":"Filed."}
            """
        }
        let assessor = try desk(action: "assess", arguments: "{\"items\":[\(rows.joined(separator: ","))]}")
        let nearest = Array(repeating: String(repeating: "z", count: 200), count: 2)
        let result = try await assessor.review(Array(repeating: candidate, count: 8),
                                               precedents: Array(repeating: nearest, count: 8))
        #expect(result.map(\.id) == Array(0..<8))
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
