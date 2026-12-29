import Foundation
import Testing
@testable import UselessAffairs

struct DebateResearchTests {
    private let ballot = Investigation(
        id: "consultation-1", question: "Should public clocks run backward on leap day?",
        source: "Ballot", observations: [], method: .question, webEnabled: true, ballotOnly: true
    )
    private let first = "leap day extra hour explanation clocks backward compensate leap year"
    private let followUp = "leap day clocks backward compensate extra hour legal timekeeping"

    private func journal(
        _ searches: [(String, [String]?)], gap: QuestionAssessment.EvidenceGap? = .unsearched
    ) -> InvestigationProgress {
        let intake = QuestionAssessment(verdict: .admit, reason: "Filed.", tools: [.searchWeb], evidenceGap: gap)
        var steps: [InvestigationStep] = [.assessed(intake, hasObservations: false)]
        for (query, paths) in searches {
            let receipt = paths.map { paths in
                SearchEvidence(retrievedAt: Date(timeIntervalSince1970: 1), sources: paths.map {
                    SearchSource(url: "https://example.org/\($0)", excerpt: "Record \($0)")
                })
            }
            steps += [.requested(query), .received(receipt)]
        }
        return InvestigationProgress(steps: steps)
    }

    @Test func aNearRepeatKeepsItsEvidenceAndDoesNotInvalidateOlderJournals() {
        let initial = journal([(first, ["a"])])
        #expect(!initial.repeatsResearch(followUp))
        #expect(!ballot.shouldCloseResearch(after: initial))
        let progress = journal([(first, ["a"]), (followUp, ["b"])])
        #expect(ballot.shouldCloseResearch(after: progress))
        #expect(progress.sources.map(\.url) == ["https://example.org/a", "https://example.org/b"])
        let historical = InvestigationProgress(steps: progress.steps + [.requested("clock synchronization")])
        #expect(progress.canAdvance(to: historical, for: ballot))
        #expect(!ballot.shouldCloseResearch(after: historical))

        var factual = ballot
        factual.ballotOnly = nil
        #expect(!factual.shouldCloseResearch(after: progress))
    }

    @Test func changingDatesDirectionOrNegationCanChangeTheAnswer() {
        let route = "express trains from London to Oxford public holiday timetable"
        let reverse = "express trains from Oxford to London public holiday timetable"
        let cats = "municipal park permits for cats but not dogs"
        let dogs = "municipal park permits for dogs but not cats"
        for (a, b) in [(first, first + " 2026"), (first + " 2024", first + " 2028"),
                       (first, first + " not"), (cats, dogs), (route, reverse), (first, "payroll rules for overtime")] {
            #expect(!journal([(a, ["a"])]).repeatsResearch(b))
            let progress = journal([(a, ["a"]), (b, ["a", "b"])])
            #expect(!ballot.shouldCloseResearch(after: progress))
        }
    }

    @Test func overlapMustBeSubstantialInBothDirections() {
        let topic = "public clocks leap day civil time"
        let close = topic + " correction rules"
        let wider = close + " payroll"
        for (a, b) in [(topic, close), (close, topic)] {
            #expect(ballot.shouldCloseResearch(after: journal([(a, ["a"]), (b, ["b"])])))
        }
        for (a, b) in [(topic, wider), (wider, topic), ("leap year clock", "leap year clock rule")] {
            #expect(!ballot.shouldCloseResearch(after: journal([(a, ["a"]), (b, ["b"])])))
        }
    }

    @Test func onlyIndependentFollowUpsCanExhaustALead() {
        for paths: [String]? in [nil, [], ["a"]] {
            let searches = [(first, ["a"]), ("civil calendars", paths)]
            #expect(ballot.shouldCloseResearch(after: journal(searches)))
            #expect(!ballot.shouldCloseResearch(after: journal(searches, gap: nil)))
        }
        #expect(!ballot.shouldCloseResearch(after: journal([(first, [])], gap: .inconclusive("old query"))))
        #expect(ballot.shouldCloseResearch(after: journal([(first, []), ("civil calendars", [])])))
        let distinct = journal([(first, ["a"]), ("civil calendars", ["b"]), ("clock makers", ["c"])])
        #expect(!ballot.shouldCloseResearch(after: distinct))
        let recycled = journal([(first, ["a"]), ("civil calendars", ["b"]), ("clock makers", ["a"])])
        #expect(ballot.shouldCloseResearch(after: recycled))
    }
}
