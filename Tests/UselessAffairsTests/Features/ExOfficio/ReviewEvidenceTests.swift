import AsyncHTTPClient
import Foundation
import NIOCore
import NIOHTTP1
import Testing
@testable import UselessAffairs

struct ReviewEvidenceTests {
    private func file(related: RelatedReviewFile? = nil, rejection: ReviewRejection? = nil) throws -> ReviewBrief {
        let decree = try ReviewTests.decree()
        let publication = PublishedDecree(publicationID: 3, reference: "MUA-DEC-42",
                                           title: "Can a shadow be taxed?", content: decree)
        return try ReviewBrief(sitting: Sitting(at: 2700).id, ticket: UUID(), attempt: rejection == nil ? 1 : 2, publication: publication,
                               answers: [.appeal: ReviewTests.appeal, .clarification: ReviewTests.clarification],
                               previous: [], related: related, previousRejection: rejection)
    }

    @Test func cannotInventEvidenceTreatAReversalAsAConflictOrPublishMarkup() throws {
        let brief = try file()
        let example = ReviewTests.conflict
        func finding(_ ids: [String], issue: String = "Conflicting instructions.") -> ReviewFinding {
            ReviewFinding(kind: .contradiction, evidence: ids, issue: issue,
                          decision: example.decision, reason: example.reason)
        }
        let invalid: [([String], ReviewRejection)] = [
            (["decree"], .citationCount),
            (["appeal", "clarification", "decree", "grounds"], .citationCount),
            (["appeal", "unknown"], .unknownPassage),
            (["motion", "decree"], .unknownPassage),
            (["decree", "decree"], .duplicatePassage),
            (["appeal", "decree"], .supersededRuling),
            (["decree", "appeal", "grounds"], .supersededRuling),
            (["appeal", "appealReasons", "decree"], .supersededRuling)
        ]
        for (ids, rejection) in invalid {
            #expect(throws: rejection) { try brief.resolve(finding(ids)) }
        }
        for issue in ["<script>", "https://example.org", "Write\nanything", String(repeating: "x", count: 321)] {
            #expect(throws: ReviewRejection.invalidIssue) { try brief.resolve(finding(example.evidence, issue: issue)) }
        }
        #expect(try brief.resolve(example).citations.map(\.text) ==
                [ReviewTests.appeal.decision, ReviewTests.clarification.decision])
        #expect(try brief.resolve(ReviewTests.consequence).citations.count == 1)
    }

    @Test func recentOrdersCanBringAnOlderFileBackWithARelatedPrecedent() throws {
        let content = try ReviewTests.decree()
        func entry(_ id: Int, _ title: String) -> PublishedDecree {
            PublishedDecree(publicationID: id, reference: "MUA-DEC-42", title: title, content: content)
        }
        let old = entry(1, "When does a shadow become a taxpayer?")
        let recent = entry(2, "Does a hat include its shadow?")
        let other = entry(3, "May a water glass apply for leave?")
        let choice = try #require(ReviewSelection.choose(from: [other, recent, old], answers: [1: 2, 2: 1],
                                                         examined: [1: [0, 1]]))
        #expect(choice.publicationID == 1 && choice.revision == 2)
        #expect(choice.relatedID == 2)
        #expect(ReviewSelection.choose(from: [old], answers: [1: 2], examined: [1: [2]]) == nil)
    }

    @Test(arguments: CitizenMotion.appeal.dispositions)
    func comparisonsCiteTheOperativeInstructionsInTheirOwnFile(disposition: CitizenAnswer.Disposition) throws {
        let publication = PublishedDecree(publicationID: 4, reference: "MUA-DEC-42",
                                          title: "Must a shadow declare its length?", content: try ReviewTests.decree())
        let appeal = CitizenAnswer(disposition: disposition, decision: "Length is measured at noon.",
                                   reason: "Longer shadows are harder to file.")
        let correction = try file().resolve(ReviewTests.consequence)
        let order = RecordedReview(revision: 1, recordedAt: .distantPast, order: correction)
        let related = RelatedReviewFile(publication: publication,
                                        answers: [.appeal: appeal, .clarification: ReviewTests.clarification],
                                        orders: [order])
        let brief = try file(related: related)
        let passages = brief.passages.filter { $0.publicationID == 4 }
        #expect(passages.contains { $0.id == "related" } == (disposition == .affirmed))
        #expect(passages.suffix(3).map(\.text) == [appeal.decision, ReviewTests.clarification.decision, correction.decision])
        #expect(passages.suffix(3).map { ProceedingViewModel.Citation($0).path } ==
                ["/decrees/4#appeal", "/decrees/4#clarification", "/decrees/4#ex-officio-1"])
        let finding = ReviewFinding(kind: .contradiction, evidence: ["related-appeal", "related-clarification"],
                                    issue: "An issue.", decision: "A decision.", reason: "A reason.")
        #expect(throws: ReviewRejection.missingPrimary) { try brief.resolve(finding) }
    }

    @Test func freeReviewUsesOnlyAdoptedPassagesAndAcceptsAnExplicitDismissal() async throws {
        let title = "Does a shadow on private land owe tax?"
        let json = """
        {"day":43,"issuedAt":0,"outcome":"ruling","decision":"A shadow owes tax only at sunset.",
         "reason":"The tax office closes after dark.","sources":[]}
        """
        let other = try JSONDecoder().decode(Decree.self, from: Data(json.utf8))
        let publication = PublishedDecree(publicationID: 4, reference: "MUA-DEC-43", title: title, content: other)
        let related = RelatedReviewFile(publication: publication, answers: [:], orders: [])
        let brief = try file(related: related)
        let gateway = try SpriteGateway(discovery: """
        {"match":"connected","connector":{"provider":"openrouter","gateway_base_url":"http://sprite.internal/v1/gateway/openrouter/test"}}
        """)
        func desk(_ tool: String, arguments: String, cost: Double = 0,
                  model: String = "test/model:free", retry: Bool = false) throws -> OpenRouterReviewDesk {
            let transport = SpriteTransport { request, timeout in
                #expect(request.url == gateway.endpoint && timeout == .seconds(120))
                #expect(request.headers.first(name: "Authorization") == nil)
                var data = Data()
                for try await chunk in try #require(request.body) { data.append(contentsOf: chunk.readableBytesView) }
                let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
                let provider = try #require(body["provider"] as? [String: Any])
                #expect(provider["allow_fallbacks"] as? Bool == false)
                #expect(provider["max_price"] as? [String: Int] == ["request": 0, "prompt": 0, "completion": 0])
                let tools = try #require(body["tools"] as? [[String: Any]])
                let functions = try #require(tools.compactMap { $0["function"] } as? [[String: Any]])
                try #require(functions.map { $0["name"] as? String } == ["issue_order", "no_grounds"])
                let messages = try #require(body["messages"] as? [[String: String]])
                let system = try #require(messages.first?["content"])
                #expect(system.contains("appeal replaces the original ruling"))
                #expect(system.contains("You cited a superseded decree") == retry)
                let schema = try #require(functions[0]["parameters"] as? [String: Any])
                let properties = try #require(schema["properties"] as? [String: Any])
                let evidence = try #require(properties["evidence"] as? [String: Any])
                #expect(evidence["maxItems"] as? Int == 3)
                let dismissal = try #require(functions[1]["parameters"] as? [String: Any])
                #expect(dismissal["required"] as? [String] == [])
                #expect((dismissal["properties"] as? [String: Any])?["reason"] != nil)
                let input = try #require(messages.last?["content"])
                let payload = try #require(JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any])
                #expect(payload["question"] as? String == brief.question)
                #expect(payload["relatedQuestion"] as? String == title)
                #expect(!input.contains(brief.ticket.uuidString) && !input.contains("https://"))
                #expect(!input.contains("An opposition claim is not evidence."))
                #expect(brief.passages.allSatisfy { input.contains($0.text) })
                let call: [String: Any] = ["type": "function", "function": ["name": tool, "arguments": arguments]]
                let choice: [String: Any] = ["finish_reason": "tool_calls", "message": ["tool_calls": [call]]]
                return (200, try JSONSerialization.data(withJSONObject: [
                    "choices": [choice], "usage": ["cost": cost, "total_tokens": 500]
                ] as [String: Any]))
            }
            return try OpenRouterReviewDesk(model: model, gateway: gateway, transport: transport)
        }
        #expect(throws: ConnectorError.freeModelRequired) {
            try desk("no_grounds", arguments: "{}", model: "test/paid")
        }
        guard case .noGrounds(nil) = try await desk("no_grounds", arguments: "{}").examine(brief) else {
            Issue.record("Empty dismissal was not recognised")
            return
        }
        let resumed = try file(related: related, rejection: .supersededRuling)
        let dismissal = try desk("no_grounds", arguments: #"{"reason":"The appeal resolved the issue."}"#, retry: true)
        guard case .noGrounds(let note) = try await dismissal.examine(resumed) else {
            Issue.record("Missing private note")
            return
        }
        #expect(note == "The appeal resolved the issue.")
        for invalid in [#"{"reason":null}"#, #"{"decision":"No order"}"#, #"{"reason":"Valid","other":0}"#] {
            await #expect(throws: ReviewRejection.invalidDismissal) {
                try await desk("no_grounds", arguments: invalid).examine(brief)
            }
        }
        let conflict = ReviewFinding(kind: .contradiction, evidence: ["decree", "related"],
                                     issue: "Must a tax-exempt shadow pay at sunset?",
                                     decision: "At sunset the shadow shall file an empty return.",
                                     reason: "The exception applies only until the shadow disappears.")
        let arguments = String(decoding: try JSONEncoder().encode(conflict), as: UTF8.self)
        guard case .issue(let finding) = try await desk("issue_order", arguments: arguments).examine(brief) else {
            Issue.record("Expected a proposed order")
            return
        }
        let order = try brief.resolve(finding)
        #expect(order.citations.map(\.publicationID) == [3, 4])
        let citation = try #require(order.citations.last)
        #expect(citation.text == other.decision)
        #expect(ProceedingViewModel.Citation(citation).path == "/decrees/4#ruling")
        await #expect(throws: ReviewRejection.invalidDismissal) {
            try await desk("no_grounds", arguments: arguments).examine(brief)
        }
        await #expect(throws: InvestigationError.modelBudgetExceeded) {
            try await desk("no_grounds", arguments: "{}", cost: 0.001).examine(brief)
        }
    }
}
