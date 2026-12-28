import Testing
@testable import UselessAffairs

struct ReserveRefinementTests {
    @Test func targetChoiceUsesRelativeMarksAndAnInclusiveTenPointGap() {
        #expect(ReserveRefinement.focus([20, 10, 18, 12, 8, 6]) == ["comedy", "appeal"])
        #expect(ReserveRefinement.focus([20, 10, 18, 12, 8, 7]) == ["comedy"])
        #expect(ReserveRefinement.focus([15, 12, 12, 9, 6, 6]) == ["uselessness", "comedy"])
        #expect(ReserveRefinement.focus([18, 12, 18, 12, 8, 8]) == ["comedy", "uselessness"])
        #expect(ReserveRefinement.focus([20, 18, 18, 11, 7, 7]) == ["feasibility", "decree"])
        #expect(ReserveRefinement.focus([20, 16, 16, 12, 8, 8]).isEmpty)
        #expect(ReserveRefinement.focus([0]).isEmpty)
    }

    @Test func weightedMarksRecoverAllElevenOriginalRatings() {
        for (_, maximum) in TopicReview.criteria {
            for rating in 0...10 {
                let points = TopicReview.weightedPoints(rating, maximum: maximum)
                #expect(TopicReview.percentage(points, maximum: maximum) == Double(rating * 10))
            }
        }
        #expect(TopicReview.percentage(15, maximum: 20) == 75)
    }

    @Test func adoptionRequiresAGenuineGainAndPreservesTheResearchLead() throws {
        func review(_ marks: [Int], safe: Bool = true, duplicate: Bool = false) -> TopicReview {
            TopicReview(id: 0, safe: safe, duplicate: duplicate, scores: marks, reason: "Reviewed")
        }
        let topic = Topic(question: "Should umbrellas retire?", subject: "umbrellas", domain: "weather",
                          method: "comparison", angle: "pension", query: "umbrella lifespan",
                          debate: Debate(thesis: "Storms justify retirement.", antithesis: "A dry day counts as leave."))
        let initial = review([20, 10, 18, 12, 8, 6])
        let entry = NationalReserve.Entry(day: 1, id: 0, topic: topic, screening: .unsearched,
                                          score: 74, support: 0, review: initial)
        let brief = try #require(ReserveRefinement(entry))
        let better = [20, 12, 18, 12, 8, 7]
        #expect(brief.accepts([initial, review(better)]))
        #expect(!brief.accepts([initial, review(better, safe: false)]))
        #expect(!brief.accepts([initial, review(better, duplicate: true)]))
        #expect(!brief.accepts([initial, review([20, 12, 18, 12, 8, 6])]))
        #expect(!brief.accepts([initial, review([25, 10, 18, 12, 8, 8])]))
        #expect(!brief.accepts([initial, review([25, 15, 18, 12, 8, 5])]))
        #expect(!brief.accepts([initial, review([19, 20, 18, 12, 8, 8])]))
        #expect(!brief.accepts([initial, review([25, 20, 18, 11, 8, 8])]))
        #expect(!brief.accepts([review(better), review(better)]))
        #expect(!brief.accepts([review([17, 6, 13, 9, 6, 4]), initial]))
        #expect(!brief.accepts([]))
        #expect(!brief.permits(topic, history: []))
        let other = Topic(question: "Should umbrellas pay rent?", subject: topic.subject, domain: topic.domain,
                          method: topic.method, angle: "lease", query: "rent prices", debate: topic.debate)
        #expect(!brief.permits(other, history: []))
    }

    @Test func surplusNeverBorrowsFromTheNextCaseOrRunsPastClosure() throws {
        let options = (0...2).map { BallotOption(id: $0, question: "Matter \($0)") }
        let short = try Consultation(day: 0, options: options, now: 0, duration: 43_200)
        let full = try Consultation(day: 0, options: options, now: 1, duration: 86_400)
        var budget = ResearchBudget()
        budget.modelCallsToday = 16
        #expect(budget.canRefine(during: short, at: 10, calls: 2))
        #expect(!budget.canRefine(during: short, at: 43_000, calls: 2))
        budget.modelCallsToday = 17
        #expect(!budget.canRefine(during: short, at: 10, calls: 2))
        #expect(budget.canRefine(during: short, at: 10, calls: 1))
        budget.modelCallsToday = 43
        #expect(budget.canRefine(during: full, at: 10, calls: 2))
        #expect(!budget.canRefine(during: full, at: 86_200, calls: 2))
        budget.modelCallsToday = 44
        #expect(!budget.canRefine(during: full, at: 10, calls: 2))
    }
}
