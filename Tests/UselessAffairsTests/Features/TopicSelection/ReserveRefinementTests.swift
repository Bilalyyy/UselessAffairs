import Testing
@testable import UselessAffairs

struct ReserveRefinementTests {
    @Test func targetChoiceOnlyConsidersResidualRelevance() {
        #expect(ReserveRefinement.focus([8, 2, 5, 0, 9, 5, 6]) == ["necessity", "publicBenefit"])
        #expect(ReserveRefinement.focus([2, 10, 3, 0, 15, 10, 15]) == ["jurisdiction"])
        #expect(ReserveRefinement.focus([6, 6, 3, 3, 15, 10, 15]) == ["publicBenefit", "jurisdiction"])
        #expect(ReserveRefinement.focus([4, 4, 2, 2, 8, 5, 6]).isEmpty)
        #expect(ReserveRefinement.focus([0]).isEmpty)
    }

    @Test func weightedMarksRecoverAllElevenOriginalRatings() {
        for (_, maximum) in InstitutionalAssessment.criteria {
            for rating in 0...10 {
                let points = TopicReview.weightedPoints(rating, maximum: maximum)
                #expect(TopicReview.percentage(points, maximum: maximum) == Double(rating * 10))
            }
        }
        #expect(TopicReview.percentage(15, maximum: 20) == 75)
    }

    @Test func adoptionRequiresAGenuineGainAndPreservesTheResearchLead() throws {
        func review(_ marks: [Int], id: Int = 1, safe: Bool = true, duplicate: Bool = false) -> TopicReview {
            TopicReview(id: id, safe: safe, duplicate: duplicate, scores: marks, reason: "Reviewed")
        }
        let topic = Topic(question: "Should umbrellas retire?", subject: "umbrellas", domain: "weather",
                          method: "comparison", angle: "pension", query: "umbrella lifespan",
                          debate: Debate(thesis: "Storms justify retirement.", antithesis: "A dry day counts as leave."))
        let initial = review([10, 2, 4, 1, 12, 8, 12], id: 0)
        let entry = NationalReserve.Entry(day: 1, id: 0, topic: topic, screening: .unsearched,
                                          score: 74, support: 0, review: initial)
        let brief = try #require(ReserveRefinement(entry))
        let better = [6, 2, 4, 1, 12, 8, 12]
        #expect(brief.accepts([initial, review(better)]))
        #expect(!brief.accepts([initial, review(better, safe: false)]))
        #expect(!brief.accepts([initial, review(better, duplicate: true)]))
        #expect(!brief.accepts([initial, review(better, id: 0)]))
        // Quality gains cannot offset a two-point loss or an unchanged primary target.
        #expect(!brief.accepts([initial, review([8, 2, 4, 1, 15, 10, 15])]))
        #expect(!brief.accepts([initial, review([10, 0, 2, 1, 12, 8, 12])]))
        // Protect the second target and each independent quality mark.
        #expect(!brief.accepts([initial, review([4, 2, 5, 1, 12, 8, 12])]))
        for index in 4...6 {
            var worse = better
            worse[index] -= 1
            #expect(!brief.accepts([initial, review(worse)]))
        }
        #expect(!brief.accepts([review(better, id: 0), review(better)]))
        #expect(!brief.accepts([review([16, 2, 4, 1, 12, 8, 12], id: 0), review(initial.scores)]))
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
