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
        {"items":[{"id":0,"safe":true,"duplicate":false,"decree":8,"appeal":9,"feasibility":7,
        "originality":8,"comedy":7,"uselessness":9,"reason":"A matter of public indifference."}]}
        """)
        let reviews = try await assessor.review([proposals[0]], precedents: [[]])
        #expect(reviews.first?.scores == [23, 14, 16, 11, 8, 9])
    }

    @Test func revisionPreservesTheLeadAndRestoresPresentationOrder() async throws {
        let original = Topic(question: "Should umbrellas retire?", subject: "umbrellas", domain: "weather",
                             method: "comparison", angle: "pension", query: "umbrella lifespan",
                             debate: Debate(thesis: "Storms justify retirement.", antithesis: "A dry day counts as leave."))
        let review = TopicReview(id: 7, safe: true, duplicate: false, scores: [20, 10, 18, 12, 8, 6], reason: "Reviewed")
        let entry = NationalReserve.Entry(day: 2, id: 7, topic: original, screening: .unsearched,
                                          score: 74, support: 0, review: review)
        let job = try #require(ReserveRefinement(entry))
        let writer = try desk(action: "rewrite", arguments: """
        {"items":[{"question":"Do folded umbrellas accrue pension rights during droughts?",
        "thesis":"All standby duty must be pensionable.","antithesis":"An unpaid drought is a holiday.","angle":"standby"}]}
        """)
        let revision = try await writer.rewrite(job)
        #expect(job.permits(revision, history: []))
        #expect(!job.permits(revision, history: [.init(day: 5, topic: revision)]))
        let arguments = """
        {"items":[{"id":1,"safe":true,"duplicate":false,"decree":8,"appeal":6,"feasibility":8,
        "originality":9,"comedy":5,"uselessness":8,"reason":"Reviewed","sameMatter":true},
        {"id":0,"safe":true,"duplicate":false,"decree":8,"appeal":7,"feasibility":8,
        "originality":9,"comedy":6,"uselessness":8,"reason":"Reviewed","sameMatter":true}]}
        """
        let reviewer = try desk(action: "assess", arguments: arguments)
        let pair = try await reviewer.compare(revision, original, precedents: [])
        #expect(pair.map(\.id) == [0, 1])
        #expect(job.accepts(Array(pair.reversed())))
        let changed = arguments.replacingOccurrences(of: "\"sameMatter\":true", with: "\"sameMatter\":false")
        let mismatch = try desk(action: "assess", arguments: changed)
        #expect(try await mismatch.compare(revision, original, precedents: []).isEmpty)
    }

    @Test func rejectsOutOfRangeRatingsBeforeWeightingWithoutLosingValidPeers() async throws {
        let topic = Topic(question: "Should lifts qualify for mileage reimbursement?", subject: "lifts",
                          domain: "transport", method: "comparison", angle: "mileage", query: "lift travel distance")
        func row(_ id: Int, mark: Int) -> String {
            """
            {"id":\(id),"safe":true,"duplicate":false,"decree":10,"appeal":10,"feasibility":10,
            "originality":10,"comedy":10,"uselessness":\(mark),"reason":"Reviewed."}
            """
        }
        let invalid = row(0, mark: Int.max)
        let mixed = try desk(action: "assess", arguments: "{\"items\":[\(invalid),\(row(1, mark: 10))]}")
        let reviews = try await mixed.review([topic, topic], precedents: [[], []])
        #expect(!reviews[0].safe)
        #expect(reviews[1].scores == [25, 20, 20, 15, 10, 10])
        let rejected = try desk(action: "assess", arguments: "{\"items\":[\(invalid)]}")
        await #expect(throws: EditorialError.invalidOutput) { try await rejected.review([topic], precedents: [[]]) }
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
            {"id":\(id),"safe":true,"duplicate":false,"decree":8,"appeal":9,"feasibility":7,
            "originality":8,"comedy":7,"uselessness":9,"reason":"Filed."}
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
