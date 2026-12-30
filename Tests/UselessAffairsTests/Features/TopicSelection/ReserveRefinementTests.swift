import Testing
@testable import UselessAffairs

struct ReserveRefinementTests {
    @Test func aBlindPreferenceMustBeExplicitAndPreserveTheOriginal() throws {
        let topic = Topic(ballotQuestion: "Can an umbrella retire?", foundingReference: 3)
        let initial = TopicReview.ranked(0, .eligible, reason: "Specify the grounds for retirement.")
        let entry = NationalReserve.Entry(day: 1, id: 0, topic: topic, screening: .unsearched,
                                          support: 0, review: initial)
        var job = try #require(ReserveRefinement(entry))
        #expect(job.feedback == initial.reason)
        #expect(!job.permits(topic, history: []))
        let draft = Topic(ballotQuestion: "May an umbrella retire after forty days of rain?", foundingReference: 3)
        #expect(job.permits(draft, history: []))
        #expect(!job.permits(Topic(ballotQuestion: draft.question), history: []))
        let copy = Topic(ballotQuestion: FoundingCommission.catalogue[0].question, foundingReference: 3)
        #expect(!job.permits(copy, history: []))
        #expect(!job.permits(draft, history: [.init(day: 5, topic: draft)]))
        for first in [true, false] {
            for preference in BlindReview.Preference.allCases {
                job.record(.init(preferred: preference, reason: "A clear preference."), draftFirst: first)
                #expect(job.approved == (preference == (first ? .first : .second)))
            }
        }
        job.record(.init(preferred: .first, reason: ""), draftFirst: true)
        #expect(!job.approved)
    }

    @Test func aSittingCanPauseAtTheDraftButCannotSpendThePublicationMargin() throws {
        let options = (0...2).map { BallotOption(id: $0, question: "Matter \($0)") }
        let poll = try Consultation(day: Sitting(at: 900).id, options: options, now: 0, duration: 900)
        let budget = ResearchBudget()
        #expect(budget.canRefine(during: poll, at: 600, calls: 2))
        #expect(budget.canRefine(during: poll, at: 719, calls: 1))
        #expect(!budget.canRefine(during: poll, at: 720, calls: 1))
        #expect(!budget.canRefine(during: poll, at: 720, calls: 2))
    }

    @Test func surplusNeverBorrowsFromTheNextCaseOrRunsPastClosure() throws {
        let options = (0...2).map { BallotOption(id: $0, question: "Matter \($0)") }
        let short = try Consultation(day: 0, options: options, now: 0, duration: 43_200)
        let full = try Consultation(day: 0, options: options, now: 1, duration: 86_400)
        var budget = ResearchBudget()
        budget.modelCallsToday = ResearchBudget.dailyModelCalls - 29
        #expect(budget.canRefine(during: short, at: 10, calls: 2))
        #expect(!budget.canRefine(during: short, at: 43_000, calls: 2))
        budget.modelCallsToday = ResearchBudget.dailyModelCalls - 28
        #expect(!budget.canRefine(during: short, at: 10, calls: 2))
        #expect(budget.canRefine(during: short, at: 10, calls: 1))
        budget.modelCallsToday = ResearchBudget.dailyModelCalls - 2
        #expect(budget.canRefine(during: full, at: 10, calls: 2))
        #expect(!budget.canRefine(during: full, at: 86_200, calls: 2))
        budget.modelCallsToday = ResearchBudget.dailyModelCalls - 1
        #expect(!budget.canRefine(during: full, at: 10, calls: 2))
    }
}
