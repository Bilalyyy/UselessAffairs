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

    @Test func lowOriginalityAffectsRankWithoutVetoingAnOtherwiseQualifiedMotion() throws {
        let assessment = try #require(InstitutionalAssessment(ratings: [2, 1, 1, 1, 5, 8, 2]))
        let candidate = review(assessment.points)
        let topic = FoundingCommission.catalogue[0]
        let policy = EditorialPolicy(day: 20, history: [])
        #expect(policy.score(topic, review: candidate) == 71)
        #expect(policy.score(topic, review: candidate, onAppeal: true) == 71)
        let stronger = try #require(InstitutionalAssessment(ratings: [2, 1, 1, 1, 5, 8, 8]))
        #expect(stronger.merit > assessment.merit)
        let repeated = EditorialPolicy(day: 20, history: [.init(day: 19, topic: topic)])
        #expect(repeated.score(topic, review: candidate, onAppeal: true) == nil)
    }

    @Test func appealsCannotWaiveQualityOrThePublicInterestCeiling() throws {
        let policy = EditorialPolicy(day: 20, history: [])
        let topic = FoundingCommission.catalogue[0]
        for points in [[20, 10, 1, 0, 15, 10, 15], [0, 0, 0, 0, 7, 10, 15],
                       [0, 0, 0, 0, 15, 4, 15],
                       [0, 0, 0, 0, 16, 10, 15], [20, 10, 0, 0, 8, 5, 6]] {
            #expect(policy.score(topic, review: review(points), onAppeal: true) == nil)
        }
        let marginal = review([20, 8, 1, 0, 8, 5, 6])
        #expect(policy.score(topic, review: marginal) == nil)
        #expect(policy.score(topic, review: marginal, onAppeal: true) == 50)
        #expect(policy.score(topic, review: review([20, 10, 0, 0, 12, 6, 12])) == 60)
    }

    @Test func archivedDecisionsRetainTheirOriginalScale() throws {
        let marks = review([20, 10, 18, 12, 8, 6])
        let entry = NationalReserve.Entry(day: 0, id: 3, topic: FoundingCommission.catalogue[0],
                                          screening: .unsearched, support: 0, review: marks)
        var job = try #require(ReserveRefinement(entry))
        #expect(marks.merit == 74)
        job.comparison = [marks, review([20, 12, 18, 12, 8, 7], id: 1)]
        // A real pre-ranking record has marks and targets but no feedback.
        let json = try JSONEncoder().encode(job)
        var fields = try #require(JSONSerialization.jsonObject(with: json) as? [String: Any])
        fields.removeValue(forKey: "feedback")
        fields["targets"] = ["publicBenefit"]
        let archived = try JSONDecoder().decode(ReserveRefinement.self, from: JSONSerialization.data(withJSONObject: fields))
        #expect(archived.approved)
    }
}
