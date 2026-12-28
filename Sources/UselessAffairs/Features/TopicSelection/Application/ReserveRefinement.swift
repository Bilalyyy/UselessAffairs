/// One attempt belongs to the original candidacy. Its ballot and marks are immutable.
struct ReserveRefinement: Codable, Sendable {
    let origin: Int
    let candidate: Int
    let original: Topic
    let marks: [Int]
    let targets: [String]
    var draft: Topic?
    var comparison: [TopicReview]?

    var reference: AdmissionRoute { .recall(day: origin, candidate: candidate) }

    init?(_ entry: NationalReserve.Entry) {
        guard let review = entry.review, review.safe, !review.duplicate, (try? review.validate()) != nil,
              entry.topic.debate != nil else { return nil }
        let focus = Self.focus(review.scores)
        guard !focus.isEmpty else { return nil }
        origin = entry.day
        candidate = entry.id
        original = entry.topic
        marks = review.scores
        targets = focus
    }

    static func focus(_ scores: [Int]) -> [String] {
        // Legacy journals have no jurisdiction or proportionality ratings.
        // Ask about public benefit and compare both versions on the new scale.
        if scores.count == TopicReview.legacyCriteria.count { return ["publicBenefit"] }
        return InstitutionalAssessment(points: scores)?.targets ?? []
    }

    // The model may rewrite the dispute, never its identity or research lead.
    func permits(_ revision: Topic, history: [ArchivedTopic]) -> Bool {
        guard (try? revision.validate()) != nil, revision.debate != nil,
              revision.subject == original.subject, revision.domain == original.domain,
              revision.method == original.method, revision.query == original.query,
              revision.fictionalExhibit == original.fictionalExhibit,
              revision.foundingReference == original.foundingReference,
              Topic.key(revision.question) != Topic.key(original.question) else { return false }
        return !history.contains { revision.isNearDuplicate(of: $0.topic) }
    }

    /// Quality alone cannot manufacture a loss of institutional relevance.
    /// Compare with both readings when the archived scale is comparable.
    func accepts(_ results: [TopicReview]) -> Bool {
        guard results.count == 2, results.map(\.id).sorted() == [0, 1],
              results.allSatisfy({ $0.safe && !$0.duplicate && (try? $0.validate()) != nil }),
              let original = results[0].assessment, let revised = results[1].assessment,
              revised.qualifies(onAppeal: true),
              let first = targets.first,
              let primary = InstitutionalAssessment.relevance.firstIndex(where: { $0.0 == first })
        else { return false }

        for baseline in [original, InstitutionalAssessment(points: marks)].compactMap({ $0 }) {
            guard revised.relevance <= baseline.relevance - 3,
                  revised.points[primary] < baseline.points[primary],
                  zip(revised.quality, baseline.quality).allSatisfy({ $0 >= $1 }) else { return false }
            for (index, criterion) in InstitutionalAssessment.relevance.enumerated()
                where targets.contains(criterion.0) && revised.points[index] > baseline.points[index] {
                return false
            }
        }
        return true
    }

    // Adopted records are immutable, including those from the former office.
    var adoptedGain: Int? {
        guard let comparison, comparison.count == 2 else { return nil }
        switch (comparison[0].assessment, comparison[1].assessment) {
        case let (.some(original), .some(revised)):
            if let archived = InstitutionalAssessment(points: marks) {
                return revised.merit - archived.merit
            }
            // No cross-scale subtraction for an older candidacy. Limit the
            // observed gain to the headroom on its original 100-point scale.
            return min(100 - marks.reduce(0, +), revised.merit - original.merit)
        case (nil, nil) where marks.count == TopicReview.legacyCriteria.count:
            return comparison[1].merit - marks.reduce(0, +)
        default:
            return nil
        }
    }
}
