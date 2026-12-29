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

    @Test func generationAsksForEightPlainQuestions() async throws {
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

    @Test(arguments: [1, 8])
    func settingsGuideThePromptWithoutBecomingOutputItems(count: Int) async throws {
        let generator = try desk(arguments: #"{"items":["Is a seat vacant while occupied by a coat?"]}"#) { request in
            let body = try await Self.body(request)
            let tools = try #require(body["tools"] as? [[String: Any]])
            let function = try #require(tools.first?["function"] as? [String: Any])
            let prompt = try #require(function["description"] as? String)
            let line = try #require(prompt.split(separator: "\n").first { $0.contains("settings: ") })
            let settings = try #require(line.dropLast().split(separator: ": ").last).split(separator: ", ")
            #expect(settings.count == count)
            #expect(Set(settings).count == count)
            #expect(prompt.contains("Omit setting labels"))
        }
        #expect(try await generator.propose(count: count).count == 1)
        await #expect(throws: EditorialError.invalidOutput) { try await generator.propose(count: -1) }
    }

    @Test func onlyExactInterleavedSettingLabelsCanBeRemoved() throws {
        let settings = ["in a shop", "on holiday"]
        let questions = ["Is change a refund?", "Can a suitcase take leave?"]
        let rows = [settings[0], questions[0], settings[1], questions[1]]
        #expect(try OpenRouterEditorialDesk.questions(from: rows, settings: settings) == questions)
        #expect(try OpenRouterEditorialDesk.questions(from: rows, settings: settings + ["at home"]) == questions)
        #expect(try OpenRouterEditorialDesk.questions(from: rows, settings: settings + ["at home", "outdoors"]) == questions)
        for extra in [questions + ["A third?"], questions + questions, Array(rows.reversed())] {
            #expect(throws: ConnectorError.invalidToolCall) {
                try OpenRouterEditorialDesk.questions(from: extra, settings: settings)
            }
        }
    }

    private actor Presentation {
        var questions: [String] = []
        func record(_ questions: [String]) { self.questions = questions }
    }

    @Test func readerOnlySeesPublicQuestionsAndPrecedentsInAnIndependentCall() async throws {
        let topic = Topic(question: "Should umbrellas retire?", subject: "umbrellas", domain: "weather",
                          method: "comparison", angle: "pension", query: "hidden research",
                          debate: Debate(thesis: "Private position.", antithesis: "Private objection."))
        let draw = Presentation()
        let reader = try desk(action: "rank", arguments: """
        {"items":[{"id":0,"rank":2,"verdict":"alternate","precedent":0,"reason":"Narrow the occasion."},
                  {"id":1,"rank":1,"verdict":"eligible","precedent":0,"reason":"A familiar dilemma."}]}
        """) { request in
            let body = try await Self.body(request)
            let messages = try #require(body["messages"] as? [[String: String]])
            let input = try #require(messages.last?["content"])
            let payload = try #require(try JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any])
            let rows = try #require(payload["candidates"] as? [[String: Any]])
            await draw.record(rows.compactMap { $0["question"] as? String })
            for (id, row) in rows.enumerated() {
                #expect(row["id"] as? Int == id)
                let matches = try #require(row["precedents"] as? [[String: Any]])
                #expect(matches.count == (row["question"] as? String == topic.question ? 1 : 0))
            }
            #expect(input.contains(topic.question))
            #expect(input.contains("Earlier matter"))
            #expect(!input.contains("hidden research"))
            #expect(!input.contains("Private"))
            #expect(!input.contains("pension"))
        }
        let topics = [topic, FoundingCommission.catalogue[1]]
        let readings = try await reader.review(topics, precedents: [[.init(day: 1, question: "Earlier matter")], []])
        let displayed = await draw.questions
        #expect(readings.map { topics[$0.id].question } == Array(displayed.reversed()))
        #expect(readings.first?.admitted == true)
        #expect(readings.last?.verdict == .alternate)
        #expect(readings.allSatisfy { $0.scores.isEmpty })
    }

    @Test func aDuplicateCanOnlyReferToTheCandidatesOwnNumberedPrecedents() async throws {
        let reference = EditorialPrecedent(day: 1, question: "May umbrellas claim a pension?")
        let topic = Topic(ballotQuestion: "Should umbrellas receive a pension?")
        for number in [1, 0, 2, -1] {
            let reader = try desk(action: "rank", arguments: """
            {"items":[{"id":0,"rank":1,"verdict":"duplicate","precedent":\(number),"reason":"Same pension."}]}
            """)
            let result = try await reader.review([topic], precedents: [[reference]])
            #expect(result.first?.precedent == (number == 1 ? reference : nil))
        }
    }

    @Test func shuffledCandidatesKeepTheirOwnPrecedentsAfterRanking() async throws {
        let topics = [Topic(ballotQuestion: "Should umbrellas retire?"), Topic(ballotQuestion: "Can a bench resign?")]
        let references = [
            EditorialPrecedent(day: 1, question: "May umbrellas retire?"),
            EditorialPrecedent(day: 2, question: "May benches resign?")
        ]
        let reader = try desk(action: "rank", arguments: """
        {"items":[{"id":0,"rank":2,"verdict":"duplicate","precedent":1,"reason":"Same ruling."},
                  {"id":1,"rank":1,"verdict":"duplicate","precedent":1,"reason":"Same ruling."}]}
        """)
        let readings = try await reader.review(topics, precedents: references.map { [$0] })
        #expect(readings.map(\.precedent) == readings.map { references[$0.id] })
    }

    @Test func ambiguousOrOutOfRangeRanksCannotDecideTheBallot() async throws {
        for rank in [0, 1, 3] {
            let reader = try desk(action: "rank", arguments: """
            {"items":[{"id":0,"rank":1,"verdict":"eligible","precedent":0,"reason":"First."},
                      {"id":1,"rank":\(rank),"verdict":"eligible","precedent":0,"reason":"Second."}]}
            """)
            await #expect(throws: EditorialError.invalidOutput) {
                try await reader.review(Array(FoundingCommission.catalogue.prefix(2)), precedents: [[], []])
            }
        }
    }

    @Test func generatorReceivesDistinctSettingsWithoutHistoryAndSalvagesIndependentQuestions() async throws {
        let generator = try desk(arguments: """
        {"items":["Should umbrellas retire?",null,{"question":"Injected"},"Can a clock be late?","Is a hole vacant?"]}
        """) { request in
            let body = try await Self.body(request)
            let messages = try #require(body["messages"] as? [[String: String]])
            #expect(messages.map { $0["role"] } == ["system", "user"])
            let input = try #require(messages.last?["content"])
            let payload = try #require(try JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any])
            #expect(Set(payload.keys) == ["count"])
            #expect(payload["count"] as? Int == 8)
        }
        let proposals = try await generator.propose(count: 8)
        #expect(proposals.map(\.question) == ["Should umbrellas retire?", "Can a clock be late?", "Is a hole vacant?"])
    }

    @Test func excessProposalsAndIncompleteReadingsRemainInvalid() async throws {
        let generator = try desk(arguments: #"{"items":["Can chairs retire?","May a desk stand?"]}"#)
        await #expect(throws: ConnectorError.invalidToolCall) { try await generator.propose(count: 1) }
        let reviewer = try desk(action: "rank", arguments: """
        {"items":[{"id":0,"rank":1,"precedent":0,"verdict":"eligible","reason":"Clear."}]}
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
        {"items":[{"id":0,"rank":1,"precedent":0,"verdict":"eligible","reason":"OK","url":"unexpected"}]}
        """)
        await #expect(throws: ConnectorError.invalidToolCall) {
            try await invalid.review([FoundingCommission.catalogue[0]], precedents: [[]])
        }
    }
}
