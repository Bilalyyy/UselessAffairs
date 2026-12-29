/// A reference is private. The first public appearance is an ordinary candidacy.
struct CandidateReference: Codable, Hashable, Sendable {
    let day: Int
    let candidate: Int
}

/// Rebuild the working stock from recent opened ballots. No second archive of
/// questions, rejected drafts or duplicate verdicts is needed.
struct UnseenStock: Sendable {
    static let capacity = 20
    static let editionWindow = 20

    struct Entry: Sendable {
        let origin: CandidateReference
        let topic: Topic
        let review: TopicReview
        let rank: Int
    }

    let entries: [Entry]

    init(editions: [TopicEdition], history: [ArchivedTopic],
         decisions: [CandidateReference: NationalReserve.Refinement] = [:]) {
        let consumed = Set(editions.flatMap { edition in
            (edition.shortlist ?? []).compactMap { edition.stockOrigin(for: $0) }
        })
        var pool: [Entry] = []
        for edition in editions {
            guard let slate = edition.shortlist, slate.count == TopicEdition.ballotSize else { continue }
            for (rank, review) in edition.reviews.dropFirst(edition.stockCount).enumerated() {
                let id = review.id
                let origin = CandidateReference(day: edition.day, candidate: id)
                guard !slate.contains(id), !consumed.contains(origin), edition.stockOrigin(for: id) == nil,
                      edition.topics.indices.contains(id), edition.admissions?[id] == nil,
                      review.verdict == .eligible || review.verdict == .alternate,
                      (try? review.validate()) != nil else { continue }
                let topic = edition.topics[id]
                // Authored motions follow the Commission's own handover rules.
                guard topic.ballotOnly == true, topic.foundingReference == nil,
                      (try? topic.validate()) != nil, !FoundingCommission.copiesAnotherMotion(topic) else { continue }
                if review.verdict == .alternate, let decision = decisions[origin] {
                    // An alternate gets one attempt. An interrupted or rejected
                    // revision cannot enter the ballot under its original wording.
                    guard case .adopted(let job) = decision, job.origin == origin.day,
                          job.candidate == id, job.approved, !job.isReconsideration,
                          job.original == topic, job.feedback == review.reason, let draft = job.draft,
                          job.permits(draft, history: history) else { continue }
                    let accepted = TopicReview.ranked(id, .eligible, reason: "Approved after blind comparison.")
                    pool.append(Entry(origin: origin, topic: draft, review: accepted, rank: rank))
                } else {
                    pool.append(Entry(origin: origin, topic: topic, review: review, rank: rank))
                }
            }
        }
        // Prefer ready questions, then the reader's rank. Older ties go first.
        pool.sort {
            if $0.review.verdict != $1.review.verdict { return $0.review.verdict == .eligible }
            return ($0.rank, $0.origin.day) < ($1.rank, $1.origin.day)
        }
        var selected: [Entry] = []
        for entry in pool {
            guard !history.contains(where: { entry.topic.conflicts(with: $0.topic) }),
                  !selected.contains(where: { entry.topic.conflicts(with: $0.topic) }) else { continue }
            selected.append(entry)
            if selected.count == Self.capacity { break }
        }
        entries = selected
    }

    var refinement: ReserveRefinement? {
        guard let entry = entries.first(where: { $0.review.verdict == .alternate }) else { return nil }
        return ReserveRefinement(origin: entry.origin, topic: entry.topic, review: entry.review)
    }

    func seed(_ edition: inout TopicEdition) {
        let ready = entries.prefix(while: { $0.review.admitted }).prefix(TopicEdition.ballotSize)
        guard !ready.isEmpty else { return }
        edition.stockOrigins = ready.map(\.origin)
        for entry in ready {
            edition.reviews.append(.ranked(edition.topics.count, .eligible, reason: entry.review.reason))
            edition.topics.append(entry.topic)
        }
        if ready.count == TopicEdition.ballotSize { edition.shortlist = Array(edition.topics.indices) }
    }
}

extension TopicEdition {
    var stockCount: Int { stockOrigins?.count ?? 0 }

    func stockOrigin(for id: Int) -> CandidateReference? {
        guard let stockOrigins, stockOrigins.indices.contains(id) else { return nil }
        return stockOrigins[id]
    }

    // Two slates may be prepared before either opens. Check the actual
    // register at opening, including any intervening manual consultation.
    func canOpenStockDraw(after polls: [Consultation]) -> Bool {
        guard let stockOrigins else { return true }
        guard let shortlist, stockOrigins.count <= Self.ballotSize,
              Set(stockOrigins).count == stockOrigins.count else { return false }
        for id in shortlist {
            guard let origin = stockOrigin(for: id) else { continue }
            guard topics.indices.contains(id), origin.day < day,
                  polls.contains(where: { $0.day == origin.day }) else { return false }
            let topic = topics[id]
            for poll in polls where poll.day >= origin.day {
                if poll.options.contains(where: { topic.isNearDuplicate(of: Topic(ballotQuestion: $0.question)) }) {
                    return false
                }
            }
        }
        return true
    }

    // Only an intact stock ballot can have zero selection debits.
    var isStockBallot: Bool {
        guard let stockOrigins, stockOrigins.count == Self.ballotSize,
              Set(stockOrigins).count == Self.ballotSize,
              stockOrigins.allSatisfy({ $0.day < day && $0.candidate >= 0 }),
              topics.count == Self.ballotSize, shortlist == Array(topics.indices),
              admissions == nil, searchesUsed == 0, reviews.count == topics.count,
              ordinarySlate == shortlist else { return false }
        return topics.allSatisfy { $0.ballotOnly == true && $0.foundingReference == nil && (try? $0.validate()) != nil }
    }
}
