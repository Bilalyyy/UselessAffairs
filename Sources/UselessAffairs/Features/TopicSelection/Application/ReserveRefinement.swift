struct BlindReview: Codable, Sendable {
    enum Preference: String, Codable, CaseIterable, Sendable { case first, second, neither }
    let preferred: Preference
    let reason: String
}

/// One attempt belongs to the original candidacy. Its ballot and marks are immutable.
struct ReserveRefinement: Codable, Sendable {
    let origin: Int
    let candidate: Int
    let original: Topic
    let marks: [Int]
    // Missing on old drafts, whose comparisons used numerical marks.
    let feedback: String?
    // Optional for drafts saved before the Ministry could reopen a debate.
    private var reconsideration: Bool?
    var isReconsideration: Bool { reconsideration == true }
    var draft: Topic?
    // Historical approvals have two sets of marks instead of a blind preference.
    var comparison: [TopicReview]?
    private var reading: BlindReview?
    private var draftFirst: Bool?

    var reference: AdmissionRoute { .recall(day: origin, candidate: candidate) }

    init?(_ entry: NationalReserve.Entry) {
        guard let review = entry.review else { return nil }
        self.init(origin: .init(day: entry.day, candidate: entry.id), topic: entry.topic,
                  review: review, requiresRevision: entry.requiresRevision)
    }

    init?(origin: CandidateReference, topic: Topic, review: TopicReview, requiresRevision: Bool = false) {
        guard review.safe, !review.duplicate,
              (try? review.validate()) != nil, (try? topic.validate()) != nil,
              review.verdict == nil || review.admitted || review.verdict == .alternate
        else { return nil }
        reconsideration = requiresRevision ? true : nil
        self.origin = origin.day
        candidate = origin.candidate
        original = topic
        marks = review.scores
        feedback = review.reason
    }

    func permits(_ revision: Topic, history: [ArchivedTopic]) -> Bool {
        guard (try? revision.validate()) != nil,
              revision.foundingReference == original.foundingReference,
              Topic.key(revision.question) != Topic.key(original.question),
              !history.contains(where: { revision.isNearDuplicate(of: $0.topic) })
        else { return false }
        if feedback != nil {
            // Only the question can change. A revised legacy matter starts
            // fresh research if elected, without inheriting the old arguments.
            return revision.ballotOnly == true && !FoundingCommission.copiesAnotherMotion(revision)
                && (!isReconsideration || !revision.isNearDuplicate(of: original))
        }
        // Replay a sealed legacy approval against its original factual lead.
        return revision.debate != nil && revision.subject == original.subject
            && revision.domain == original.domain && revision.method == original.method
            && revision.query == original.query && revision.fictionalExhibit == original.fictionalExhibit
    }

    mutating func record(_ review: BlindReview, draftFirst: Bool) {
        reading = review
        self.draftFirst = draftFirst
    }

    var approved: Bool {
        if feedback == nil {
            // Only called for a sealed adoption from a previous office.
            guard let comparison, comparison.count == 2 else { return false }
            return comparison.allSatisfy { $0.safe && !$0.duplicate && $0.verdict == nil && (try? $0.validate()) != nil }
        }
        guard let reading, let draftFirst,
              QuestionAssessment.isPlainText(reading.reason, maximumBytes: 240) else { return false }
        return reading.preferred == (draftFirst ? .first : .second)
    }
}
