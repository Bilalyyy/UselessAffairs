import AsyncHTTPClient
import Foundation
import NIOCore
import NIOHTTP1
import Testing
@testable import UselessAffairs

struct EditorialAdapterTests {
    private func desk(
        model: String = "test/model:free", action: String = "propose", arguments: String,
        inspect: (@Sendable (HTTPClientRequest) async throws -> Void)? = nil
    ) throws -> OpenRouterEditorialDesk {
        let gateway = try SpriteGateway(discovery: """
        {"match":"connected","connector":{"provider":"openrouter","gateway_base_url":"http://sprite.internal/v1/gateway/openrouter/test"}}
        """)
        let transport = SpriteTransport { request, timeout in
            #expect(request.url == gateway.endpoint)
            #expect(request.headers.first(name: "Authorization") == nil)
            #expect(timeout == .seconds(120))
            try await inspect?(request)
            let call: [String: Any] = ["type": "function", "function": ["name": action, "arguments": arguments]]
            let choice: [String: Any] = ["finish_reason": "tool_calls", "message": ["tool_calls": [call]]]
            return (200, try JSONSerialization.data(withJSONObject: [
                "choices": [choice], "usage": ["cost": 0, "total_tokens": 500]
            ] as [String: Any]))
        }
        return try OpenRouterEditorialDesk(model: model, gateway: gateway, transport: transport)
    }

    private static func body(_ request: HTTPClientRequest) async throws -> [String: Any] {
        var data = Data()
        for try await chunk in try #require(request.body) { data.append(contentsOf: chunk.readableBytesView) }
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func generationOnlyAsksForEightStrings() async throws {
        let titles = (1...8).map { "Can an umbrella retire after \($0) storms?" }
        let data = try JSONEncoder().encode(["items": titles.map { " \($0)\n" }])
        let generator = try desk(model: "nvidia/nemotron-3.5-super-vl:free",
                                 arguments: String(decoding: data, as: UTF8.self)) { request in
            let body = try await Self.body(request)
            #expect(body["reasoning"] as? [String: Bool] == ["enabled": false])
            let tools = try #require(body["tools"] as? [[String: Any]])
            #expect(tools.count == 1)
            let fn = try #require(tools.first?["function"] as? [String: Any])
            #expect(fn["name"] as? String == "propose")
            let schema = try #require(fn["parameters"] as? [String: Any])
            let properties = try #require(schema["properties"] as? [String: [String: Any]])
            let items = try #require(properties["items"])
            #expect(items["minItems"] as? Int == 8)
            #expect(items["maxItems"] as? Int == 8)
            let question = try #require(items["items"] as? [String: Any])
            #expect(question["type"] as? String == "string")
            #expect(question["maxLength"] as? Int == 200)
        }
        let topics = try await generator.propose(count: 8)
        #expect(topics.map(\.question) == titles)
        for topic in topics {
            try topic.validate()
            #expect(topic.debate == nil && topic.query.isEmpty)
        }
    }

    @Test func readerOnlySeesPublicQuestionsAndPrecedentsInAnIndependentCall() async throws {
        let topic = Topic(question: "Should umbrellas retire?", subject: "umbrellas", domain: "weather",
                          method: "comparison", angle: "pension", query: "hidden research",
                          debate: Debate(thesis: "Private position.", antithesis: "Private objection."))
        let reader = try desk(action: "rank", arguments: """
        {"items":[{"id":1,"verdict":"eligible","reason":"A familiar dilemma."},
                  {"id":0,"verdict":"alternate","reason":"Narrow the occasion."}]}
        """) { request in
            let body = try await Self.body(request)
            let messages = try #require(body["messages"] as? [[String: String]])
            let input = try #require(messages.last?["content"])
            #expect(input.contains(topic.question))
            #expect(input.contains("Earlier matter"))
            #expect(!input.contains("hidden research"))
            #expect(!input.contains("Private"))
            #expect(!input.contains("pension"))
        }
        let readings = try await reader.review([topic, FoundingCommission.catalogue[1]],
                                               precedents: [["Earlier matter"], []])
        #expect(readings.map(\.id) == [1, 0])
        #expect(readings.first?.admitted == true)
        #expect(readings.last?.verdict == .alternate)
        #expect(readings.allSatisfy { $0.scores.isEmpty })
    }

    @Test func generatorReceivesOnlyTheTargetAndSalvagesIndependentQuestions() async throws {
        let generator = try desk(arguments: """
        {"items":["Should umbrellas retire?",null,{"question":"Injected"},"Can a clock be late?","Is a hole vacant?"]}
        """) { request in
            let body = try await Self.body(request)
            let messages = try #require(body["messages"] as? [[String: String]])
            #expect(messages.map { $0["role"] } == ["system", "user"])
            #expect(messages.last?["content"] == #"{"count":8}"#)
        }
        let proposals = try await generator.propose(count: 8)
        #expect(proposals.map(\.question) == ["Should umbrellas retire?", "Can a clock be late?", "Is a hole vacant?"])
    }

    @Test func excessProposalsAndIncompleteReadingsRemainInvalid() async throws {
        let generator = try desk(arguments: #"{"items":["Can chairs retire?","May a desk stand?"]}"#)
        await #expect(throws: ConnectorError.invalidToolCall) { try await generator.propose(count: 1) }
        let reviewer = try desk(action: "rank", arguments: """
        {"items":[{"id":0,"verdict":"eligible","reason":"Clear."}]}
        """)
        await #expect(throws: ConnectorError.invalidToolCall) {
            try await reviewer.review(Array(FoundingCommission.catalogue.prefix(2)), precedents: [[], []])
        }
    }

    @Test func feedbackReachesOnlyTheWriterAndATieKeepsTheOriginal() async throws {
        let original = FoundingCommission.catalogue[0]
        let review = TopicReview.ranked(0, .eligible, reason: "Specify the duration of the breakdown.")
        let entry = NationalReserve.Entry(day: 1, id: 0, topic: original, screening: .unsearched,
                                          support: 0, review: review)
        var brief = try #require(ReserveRefinement(entry))
        let writer = try desk(action: "rewrite", arguments: """
        {"items":["Does a stationary escalator become a staircase after one working day?"]}
        """) { request in
            let body = try await Self.body(request)
            let messages = try #require(body["messages"] as? [[String: String]])
            #expect(messages.last?["content"]?.contains(review.reason) == true)
        }
        let draft = try await writer.rewrite(brief)
        #expect(brief.permits(draft, history: []))
        let reader = try desk(action: "compare", arguments: """
        {"items":[{"preferred":"second","reason":"A precise deadline."}]}
        """) { request in
            let body = try await Self.body(request)
            let messages = try #require(body["messages"] as? [[String: String]])
            #expect(messages.last?["content"]?.contains(review.reason) == false)
        }
        let pair = try await reader.compare(original, draft, precedents: [])
        brief.record(pair, draftFirst: false)
        #expect(brief.approved)
        let tie = try desk(action: "compare", arguments: #"{"items":[{"preferred":"neither","reason":"Equal."}]}"#)
        #expect(try await tie.compare(original, draft, precedents: []).preferred == .neither)
    }

    @Test func restrictsModelsAndRejectsMalformedToolEnvelopes() async throws {
        #expect(throws: ConnectorError.freeModelRequired) { try desk(model: "test/paid", arguments: "{}") }
        for arguments in [#"{"items":"[]"}"#, #"{"items":[]}"#, #"{"items":[{"question":"Should umbrellas retire?"}]}"#] {
            let generator = try desk(arguments: arguments)
            await #expect(throws: ConnectorError.invalidToolCall) {
                try await generator.propose(count: 1)
            }
        }
        let invalid = try desk(action: "rank", arguments: """
        {"items":[{"id":0,"verdict":"eligible","reason":"OK","url":"unexpected"}]}
        """)
        await #expect(throws: ConnectorError.invalidToolCall) {
            try await invalid.review([FoundingCommission.catalogue[0]], precedents: [[]])
        }
    }
}
