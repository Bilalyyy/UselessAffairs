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
    // A reused prefix has already been reviewed in its origin edition.
    var stockOrigins: [CandidateReference]?
    // Absent in working journals and older, unpruned editions.
    var retainedIDs: [Int]?
    var archivedSearchCount: Int?
    var topics: [Topic] = []
    var reviews: [TopicReview] = []
    // Historical dossiers carried scores and paid screening receipts.
    var scores: [Int: Int] = [:]
    var checks: [Int: SearchEvidence] = [:]
    var decisions: [EvidenceReview] = []
    var shortlist: [Int]? = nil
    // Legacy ballots have only ordinary nominations. Imported receipts never
    // enter checks or decisions, which account for this edition's paid work.
    var admissions: [Int: SpecialAdmission]? = nil
    var attempts = 0
    var pendingSearch: Int?
    // A short first batch must never permit an unbounded series of supplements.
    var supplementStarted: Bool?
    // Missing in editions saved before optional batch recovery.
    var skippedSupplement: Bool? = nil
    var revision = 0

    static let modelLimit = 6
    static let legacySearchLimit = 5
    static let batchSize = 8
    static let ballotSize = 3

    var searchesUsed: Int {
        if let archivedSearchCount { return archivedSearchCount }
        return checks.count + decisions.filter { checks[$0.id] == nil }.count + (pendingSearch == nil ? 0 : 1)
    }

    // Historical screening costs still count against the winner’s allowance.
    var remainingInvestigationCredits: Int { ResearchBudget.maximumCredits - searchesUsed }

    var ranking: [Int] {
        let ordered = reviews.filter(\.admitted).map(\.id)
        if scores.isEmpty { return ordered }
        // Older editions may already have committed weighted assessments.
        // Reviews can arrive out of order. Candidate IDs remain stable across checkpoints.
        let tieBreakers = reviews.reduce(into: [Int: Int]()) { $0[$1.id] = $1.creativeMerit }
        let archived = scores.keys.sorted { a, b in
            let left = (scores[a] ?? 0, tieBreakers[a] ?? 0)
            let right = (scores[b] ?? 0, tieBreakers[b] ?? 0)
            return left == right ? a < b : left > right
        }
        return archived + ordered.filter { scores[$0] == nil }
    }

    var ordinarySlate: [Int] {
        let ids = ranking.filter { screening(for: $0) != nil }
        // The reader ranks a diverse slate. Founding seats affect participation
        // only. Restore reader order for ties and zero-vote recommendations.
        let preferred = ids.filter { topic(for: $0)?.foundingReference != nil }.prefix(foundingSeats ?? 0)
        var chosen: [Int] = []
        for id in Array(preferred) + ids {
            guard chosen.count < Self.ballotSize else { break }
            guard let candidate = topic(for: id) else { continue }
            if !chosen.contains(where: { topic(for: $0)?.conflicts(with: candidate) == true }) { chosen.append(id) }
        }
        return ids.filter(chosen.contains)
    }

    enum Stage: Equatable { case propose, review, finalize }

    var hasFreshProposals: Bool { topics.count > stockCount }
    var hasFreshReviews: Bool { reviews.count > stockCount }

    // A new batch must leave room for its independent reading.
    var callsNeeded: Int {
        switch next {
        case .propose: 2
        case .review: 1
        case .finalize: 0
        }
    }

    var next: Stage {
        let calls = Self.modelLimit - attempts
        guard shortlist == nil, calls > 0, skippedSupplement != true else { return .finalize }
        if !hasFreshProposals { return calls >= 2 ? .propose : .finalize }
        if reviews.count < topics.count { return .review }
        if calls >= 2, supplementStarted != true, topics.count - stockCount <= Self.batchSize,
           ordinarySlate.count < Self.ballotSize { return .propose }
        return .finalize
    }

    var slate: [Topic] { (shortlist ?? []).compactMap { topic(for: $0) } }

    var slateForArchive: [Topic] {
        guard let shortlist, shortlist.count == Self.ballotSize else { return [] }
        return shortlist.compactMap { id in
            if stockOrigin(for: id) != nil { return nil }
            if case .recall = admissions?[id]?.route { return nil }
            return topic(for: id)
        }
    }
}
