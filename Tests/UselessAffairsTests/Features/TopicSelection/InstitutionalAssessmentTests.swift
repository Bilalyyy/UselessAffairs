import Foundation
import Testing
@testable import UselessAffairs

struct InstitutionalAssessmentTests {
    private func review(_ points: [Int], id: Int = 0) -> TopicReview {
        TopicReview(id: id, safe: true, duplicate: false, scores: points, reason: "Reviewed")
    }

    @Test func onlyGroundsForInterventionCountAgainstTheApplicant() throws {
        let ratings = [2, 2, 2, 2, 8, 8, 8]
        let initial = try #require(InstitutionalAssessment(ratings: ratings))
        #expect(initial.relevance == 12)
        #expect(initial.merit == 80)
        for index in ratings.indices {
            var changed = ratings
            changed[index] += 1
            let other = try #require(InstitutionalAssessment(ratings: changed))
            if index < 4 { #expect(other.merit < initial.merit) }
            else { #expect(other.merit > initial.merit) }
        }
        #expect(InstitutionalAssessment(ratings: [0, 0, 0, 0, 10, 10, 10])?.merit == 100)
        #expect(InstitutionalAssessment(ratings: [10, 10, 10, 10, 0, 0, 0])?.merit == 0)
        #expect(InstitutionalAssessment(ratings: [0, 0, 0, 0, 10, -1, 10]) == nil)
    }

    @Test func appealsCannotWaiveQualityOrThePublicInterestCeiling() throws {
        let policy = EditorialPolicy(day: 20, history: [])
        let topic = FoundingCommission.catalogue[0]
        for points in [[20, 10, 1, 0, 15, 10, 15], [0, 0, 0, 0, 7, 10, 15],
                       [0, 0, 0, 0, 15, 4, 15], [0, 0, 0, 0, 15, 10, 5],
                       [0, 0, 0, 0, 16, 10, 15], [20, 10, 0, 0, 8, 5, 6]] {
            #expect(policy.score(topic, review: review(points), onAppeal: true) == nil)
        }
        let marginal = review([20, 8, 1, 0, 8, 5, 6])
        #expect(policy.score(topic, review: marginal) == nil)
        #expect(policy.score(topic, review: marginal, onAppeal: true) == 50)
        #expect(policy.score(topic, review: review([20, 10, 0, 0, 12, 6, 12])) == 60)
    }

    @Test func degradationPreservesAuthorshipAndIncreasesReserveMeritOnlyOnce() throws {
        let original = FoundingCommission.catalogue[0]
        let marks = review([12, 4, 2, 1, 12, 8, 12])
        let entry = NationalReserve.Entry(day: 1, id: 0, topic: original, screening: .unsearched,
                                          score: marks.merit, support: 0, review: marks)
        var job = try #require(ReserveRefinement(entry))
        var draft = Topic(question: "Does a stationary escalator qualify for a staircase licence?",
                          subject: original.subject, domain: original.domain, method: original.method,
                          angle: "licensing", query: original.query, debate: original.debate)
        #expect(!job.permits(draft, history: []))
        draft.foundingReference = original.foundingReference
        #expect(job.permits(draft, history: []))
        let comparison = [marks, review([8, 4, 2, 1, 12, 8, 12], id: 1)]
        #expect(job.accepts(comparison))
        job.draft = draft
        job.comparison = comparison
        let replay = try JSONDecoder().decode(ReserveRefinement.self, from: JSONEncoder().encode(job))
        #expect(replay.adoptedGain == 4)
        #expect(replay.draft?.foundingReference == 1)
        #expect(replay.original == original)
    }

    @Test func archivedDecisionsRetainTheirOriginalScale() throws {
        let marks = review([20, 10, 18, 12, 8, 6])
        let entry = NationalReserve.Entry(day: 0, id: 3, topic: FoundingCommission.catalogue[0],
                                          screening: .unsearched, score: 74, support: 0, review: marks)
        var job = try #require(ReserveRefinement(entry))
        #expect(marks.merit == 74)
        job.comparison = [marks, review([20, 12, 18, 12, 8, 7], id: 1)]
        #expect(job.adoptedGain == 3)
    }
}
