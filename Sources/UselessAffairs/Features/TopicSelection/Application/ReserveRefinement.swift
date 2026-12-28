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

    // Select on the original scale so a rounded weighted mark cannot hide a tie.
    static func focus(_ scores: [Int]) -> [String] {
        let criteria = TopicReview.criteria
        guard scores.count == criteria.count else { return [] }
        let percentages = zip(scores, criteria).map { points, criterion in
            TopicReview.percentage(points, maximum: criterion.1)
        }
        let weak = criteria.indices.filter { percentages[$0] < 80 }.sorted { percentages[$0] < percentages[$1] }
        guard let first = weak.first else { return [] }
        return weak.prefix(2).compactMap { index in
            percentages[index] <= percentages[first] + 10 ? criteria[index].0 : nil
        }
    }

    // The model may rewrite the dispute, never its identity or research lead.
    func permits(_ revision: Topic, history: [ArchivedTopic]) -> Bool {
        guard (try? revision.validate()) != nil, revision.debate != nil,
              revision.subject == original.subject, revision.domain == original.domain,
              revision.method == original.method, revision.query == original.query,
              revision.fictionalExhibit == original.fictionalExhibit,
              Topic.key(revision.question) != Topic.key(original.question) else { return false }
        return !history.contains { revision.isNearDuplicate(of: $0.topic) }
    }

    /// The comparison uses fresh marks for both versions. The original journal
    /// also sets a floor, so a weak second reading cannot manufacture a gain.
    func accepts(_ results: [TopicReview]) -> Bool {
        guard results.count == 2, let first = targets.first,
              let primary = TopicReview.criteria.firstIndex(where: { $0.0 == first }),
              marks.count == TopicReview.criteria.count,
              results.allSatisfy({ $0.safe && !$0.duplicate && (try? $0.validate()) != nil })
        else { return false }
        let revised = results[1].scores
        for baseline in [marks, results[0].scores] {
            guard revised.reduce(0, +) >= baseline.reduce(0, +) + 3,
                  revised[primary] > baseline[primary] else { return false }
            for (index, criterion) in TopicReview.criteria.enumerated() {
                let protected = targets.contains(criterion.0) || criterion.0 == "uselessness" || criterion.0 == "feasibility"
                if protected && revised[index] < baseline[index] { return false }
            }
        }
        return true
    }
}
