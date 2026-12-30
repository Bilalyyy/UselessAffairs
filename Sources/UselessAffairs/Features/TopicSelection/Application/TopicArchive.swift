/// Private selection data has a shorter lifetime than a public ballot.
enum TopicArchiveStage: String, Codable, Sendable {
    case stock, finalists
}

extension TopicEdition {
    // Candidate IDs were issued before pruning. A compacted array can have
    // gaps in its original numbering, including before the winning candidate.
    func topic(for id: Int) -> Topic? {
        let index: Int
        if let retainedIDs {
            guard let offset = retainedIDs.firstIndex(of: id) else { return nil }
            index = offset
        } else {
            index = id
        }
        return topics.indices.contains(index) ? topics[index] : nil
    }

    // Removing a veto between two candidates cannot promote the latter
    // above a better-ranked proposal from another edition.
    func stockRank(of review: TopicReview, at position: Int) -> Int {
        review.stockRank ?? max(0, position - stockCount)
    }

    /// The stock and the archive must agree on which unselected questions
    /// could ever stand. Actual admission also depends on later ballots.
    func unseenQuestion(for review: TopicReview) -> Topic? {
        let id = review.id
        guard let shortlist, shortlist.count == Self.ballotSize, !shortlist.contains(id),
              stockOrigin(for: id) == nil, admissions?[id] == nil,
              review.verdict == .eligible || review.verdict == .alternate,
              (try? review.validate()) != nil, let topic = topic(for: id),
              topic.ballotOnly == true, topic.foundingReference == nil,
              (try? topic.validate()) != nil, !FoundingCommission.copiesAnotherMotion(topic) else { return nil }
        return topic
    }

    /// Only a recorded poll seals the IDs. Keep original search expenditure
    /// even when a discarded legacy proposal had its own evidence receipt.
    mutating func compact(for poll: Consultation, retaining stock: Set<CandidateReference>? = nil) throws -> TopicArchiveStage {
        guard day == poll.day, let shortlist, shortlist == poll.options.map(\.id),
              poll.options.allSatisfy({ topic(for: $0.id)?.question == $0.question }),
              pendingSearch == nil else { throw EditorialError.staleEdition }

        let finalists = Set(shortlist)
        var keep = finalists
        var retainedReviews: [TopicReview] = []
        for (position, review) in reviews.enumerated() {
            if finalists.contains(review.id) {
                retainedReviews.append(review)
            } else if stock?.contains(CandidateReference(day: day, candidate: review.id)) != false,
                      unseenQuestion(for: review) != nil {
                var candidate = review
                candidate.stockRank = stockRank(of: review, at: position)
                keep.insert(candidate.id)
                retainedReviews.append(candidate)
            }
        }

        let ids = keep.sorted()
        let retained = ids.compactMap { topic(for: $0) }
        guard retained.count == ids.count else { throw EditorialError.staleEdition }
        let spent = searchesUsed
        reviewedThrough = nil
        topics = retained
        retainedIDs = ids == Array(topics.indices) ? nil : ids
        reviews = retainedReviews
        scores = scores.filter { finalists.contains($0.key) }
        checks = checks.filter { finalists.contains($0.key) }
        decisions.removeAll { !finalists.contains($0.id) }
        if searchesUsed != spent { archivedSearchCount = spent }
        supplementStarted = nil
        skippedSupplement = nil
        return keep == finalists ? .finalists : .stock
    }
}
