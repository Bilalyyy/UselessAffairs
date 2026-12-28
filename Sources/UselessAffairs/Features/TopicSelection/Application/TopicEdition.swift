import Foundation

enum EditorialError: Error, Equatable {
    case invalidOutput, busy, exhausted, staleEdition
}

struct EvidenceReview: Codable, Sendable {
    let id: Int
    // Zero rejects the lead. An appeal can still admit the matter without it.
    let source: Int
    let reason: String
}

struct TopicEdition: Codable, Sendable {
    // Stable edition number. Paris ballots use the date of their 09:00 deadline.
    let day: Int
    // Frozen at the first reservation. Absent in pre-commission journals.
    var foundingSeats: Int?
    var topics: [Topic] = []
    var reviews: [TopicReview] = []
    var scores: [Int: Int] = [:]
    var checks: [Int: SearchEvidence] = [:]
    var decisions: [EvidenceReview] = []
    var shortlist: [Int]? = nil
    // Legacy ballots have only ordinary nominations. Imported receipts never
    // enter checks or decisions, which account for this edition's paid work.
    var admissions: [Int: SpecialAdmission]? = nil
    var attempts = 0
    var pendingSearch: Int?
    // A shared quota can run out before this edition reaches its own limit.
    var quotaExhausted = false
    // Missing in editions saved before optional batch recovery.
    var skippedSupplement: Bool? = nil
    var revision = 0

    static let modelLimit = 6
    static let searchLimit = 5
    static let batchSize = 8
    static let ballotSize = 3

    var searchesUsed: Int {
        checks.count + decisions.filter { checks[$0.id] == nil }.count + (pendingSearch == nil ? 0 : 1)
    }

    // Carry the cost of screening all candidates into the eventual winning case.
    var remainingInvestigationCredits: Int { ResearchBudget.maximumCredits - searchesUsed }

    var ranking: [Int] {
        // Reviews can arrive out of order. Candidate IDs remain stable across checkpoints.
        let tieBreakers = reviews.reduce(into: [Int: Int]()) { $0[$1.id] = $1.creativeMerit }
        return scores.keys.sorted { a, b in
            let left = (scores[a] ?? 0, tieBreakers[a] ?? 0)
            let right = (scores[b] ?? 0, tieBreakers[b] ?? 0)
            return left == right ? a < b : left > right
        }
    }

    func diverse(_ ids: [Int]) -> [Int] {
        // Give the Commission first consideration for its allotted seats.
        // Then prefer a different world, joke and method, in that order.
        // A repeated label is a preference, never a reason to leave a seat empty.
        var result: [Int] = []
        var remaining = ids
        var domains = Set<String>()
        var angles = Set<String>()
        var methods = Set<String>()
        func novelty(_ id: Int) -> Int {
            let topic = topics[id]
            let founding = topic.foundingReference != nil && result.count < (foundingSeats ?? 0)
            return (founding ? 8 : 0)
                + (domains.contains(Topic.key(topic.domain)) ? 0 : 4)
                + (angles.contains(Topic.key(topic.angle)) ? 0 : 2)
                + (methods.contains(Topic.key(topic.method)) ? 0 : 1)
        }
        while result.count < Self.ballotSize,
              let id = remaining.max(by: { novelty($0) < novelty($1) }) {
            let pick = topics[id]
            result.append(id)
            domains.insert(Topic.key(pick.domain))
            angles.insert(Topic.key(pick.angle))
            methods.insert(Topic.key(pick.method))
            remaining.removeAll { pick.conflicts(with: topics[$0]) }
        }
        // Nomination priority affects seats only. Abstention and tied votes
        // are still settled by merit, independently of authorship.
        if let foundingSeats, foundingSeats > 0 {
            return ids.filter { result.contains($0) }
        }
        return result
    }

    var eligible: [Int] {
        // Never buy the same search again if a second batch reuses its query.
        let reviewed = Set(decisions.map { Topic.key(topics[$0.id].query) })
        let accepted = Set(decisions.filter { $0.source > 0 }.map(\.id))
        return diverse(ranking.filter { accepted.contains($0) || !reviewed.contains(Topic.key(topics[$0].query)) })
    }

    var verifiedSlate: [Int] {
        diverse(ranking.filter { screening(for: $0) != nil })
    }

    enum Stage: Equatable {
        case interrupted(Int), propose, review, search(Int), verify([Int]), finalize
    }

    var next: Stage {
        if let pendingSearch { return .interrupted(pendingSearch) }
        let calls = Self.modelLimit - attempts
        guard calls > 0 else { return .finalize }
        if quotaExhausted {
            let unchecked = ranking.filter { id in
                checks[id] != nil && !decisions.contains { $0.id == id }
            }
            return unchecked.isEmpty ? .finalize : .verify(unchecked)
        }
        if topics.isEmpty { return calls >= 3 ? .propose : .finalize }
        if skippedSupplement != true, reviews.count < topics.count {
            return calls >= 2 ? .review : .finalize
        }

        // Leave room to review a second batch and verify its evidence.
        let candidates = eligible
        if skippedSupplement != true, topics.count <= Self.batchSize, candidates.count < Self.ballotSize,
           checks.keys.allSatisfy({ id in decisions.contains { $0.id == id } }),
           searchesUsed < Self.searchLimit, calls >= 3 { return .propose }
        let pending = candidates.filter { id in !decisions.contains { $0.id == id } }
        if searchesUsed < Self.searchLimit, let id = pending.first(where: { checks[$0] == nil }) {
            return .search(id)
        }
        let ids = pending.filter { checks[$0] != nil }
        return ids.isEmpty ? .finalize : .verify(ids)
    }

    var slate: [Topic] { (shortlist ?? []).map { topics[$0] } }

    var slateForArchive: [Topic] {
        guard let shortlist, shortlist.count == Self.ballotSize else { return [] }
        return shortlist.compactMap { id in
            if case .recall = admissions?[id]?.route { return nil }
            return topics[id]
        }
    }
}
