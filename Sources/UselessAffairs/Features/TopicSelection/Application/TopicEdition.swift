import Foundation

enum EditorialError: Error, Equatable {
    case invalidOutput, busy, exhausted, staleEdition
}

struct EvidenceReview: Codable, Sendable {
    let id: Int
    // Zero rejects the candidate. Positive IDs refer to the candidate's own sources.
    let source: Int
    let reason: String
}

struct TopicEdition: Codable, Sendable {
    // UTC day of selection. The ballot concerns the following day.
    let day: Int
    var topics: [Topic] = []
    var reviews: [TopicReview] = []
    var scores: [Int: Int] = [:]
    var checks: [Int: SearchEvidence] = [:]
    var decisions: [EvidenceReview] = []
    var shortlist: [Int]? = nil
    var attempts = 0
    var pendingSearch: Int?
    // A shared quota can run out before this edition reaches its own limit.
    var quotaExhausted = false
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
        scores.keys.sorted { a, b in
            let left = scores[a] ?? 0
            let right = scores[b] ?? 0
            return left == right ? a < b : left > right
        }
    }

    func diverse(_ ids: [Int]) -> [Int] {
        var result: [Int] = []
        for id in ids {
            let topic = topics[id]
            if result.contains(where: {
                let other = topics[$0]
                return Topic.key(topic.subject) == Topic.key(other.subject)
                    || Topic.key(topic.query) == Topic.key(other.query)
                    || topic.similarity(to: other) >= 0.8
            }) { continue }
            result.append(id)
        }
        return result
    }

    var eligible: [Int] {
        // Never buy the same search again if a second batch reuses its query.
        let reviewed = Set(decisions.map { Topic.key(topics[$0.id].query) })
        let accepted = Set(decisions.filter { $0.source > 0 }.map(\.id))
        return diverse(ranking.filter { accepted.contains($0) || !reviewed.contains(Topic.key(topics[$0].query)) })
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
        if reviews.count < topics.count { return calls >= 2 ? .review : .finalize }

        // Leave room to review a second batch and verify its evidence.
        if topics.count == Self.batchSize, eligible.count < Self.ballotSize,
           checks.keys.allSatisfy({ id in decisions.contains { $0.id == id } }),
           searchesUsed < Self.searchLimit, calls >= 3 { return .propose }
        let pending = eligible.prefix(Self.ballotSize).filter { id in !decisions.contains { $0.id == id } }
        if searchesUsed < Self.searchLimit, let id = pending.first(where: { checks[$0] == nil }) {
            return .search(id)
        }
        let ids = pending.filter { checks[$0] != nil }
        return ids.isEmpty ? .finalize : .verify(ids)
    }

    var slate: [Topic] { (shortlist ?? []).map { topics[$0] } }
}
