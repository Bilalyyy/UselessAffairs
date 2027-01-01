import Foundation

/// Only opened ballots establish a precedent. The date limit on rotation
/// penalties never applies to duplicate checks or to a reader's references.
protocol InstitutionalMemory: Sendable {
    func latestPrecedent(before day: Int) async throws -> Int?
    func recentHistory(before day: Int) async throws -> [ArchivedTopic]
    func conflicts(for topics: [Topic], before day: Int) async throws -> [ArchivedTopic]
    /// One result per candidate in input order, even when no precedent matches.
    func matches(for topics: [Topic], before day: Int, excluding: ArchivedTopic?) async throws -> [EditorialMatches]
}

/// A lossless candidate filter. The actual verdict always uses Topic's Swift rules.
struct TopicFingerprint {
    private let words: Set<Substring>
    private let exact: [String]

    init(_ topic: Topic) {
        words = topic.comparisonWords
        var keys: [String] = []
        if topic.ballotOnly != true {
            keys.append("subject:" + Topic.key(topic.subject).precomposedStringWithCanonicalMapping)
        }
        if !topic.query.isEmpty {
            keys.append("query:" + Topic.key(topic.query).precomposedStringWithCanonicalMapping)
        }
        exact = keys
    }

    // SQLite compares bytes. Swift considers canonically equivalent strings equal.
    private func term(_ word: Substring) -> String {
        "word:" + String(word).precomposedStringWithCanonicalMapping
    }

    var terms: [String] { words.map(term) + exact }

    // Each distinct word contributes one hit. A matching legacy subject
    // or research query qualifies on its own, regardless of shared words.
    struct Probe: Encodable {
        let weights: [String: Int]
        let required: Int
    }

    func probe(forReview: Bool) -> Probe {
        // Intersection / union >= threshold implies intersection >= threshold
        // times the candidate's word count. Each omitted common word can account
        // for at most one hit. Fall back to all words for short or generic titles.
        let minimum = Int((Double(words.count) * Topic.nearDuplicateThreshold).rounded(.up))
        let substantive = words.filter(Topic.isSubstantive)
        let omitted = words.count - substantive.count
        let skipCommon = minimum > omitted
        let near = skipCommon ? minimum - omitted : minimum
        // Only a reader can use a weaker reference, which requires two
        // substantive words. Otherwise keep the near-copy floor, especially
        // when the fallback above includes very common words.
        let allowRelated = forReview && substantive.count >= 2
        let required = max(1, allowRelated ? min(2, near) : near)
        var weights: [String: Int] = [:]
        for word in skipCommon ? substantive : words { weights[term(word)] = 1 }
        if !forReview {
            for key in exact { weights[key] = required }
        }
        return Probe(weights: weights, required: required)
    }
}

/// One conflicting precedent suffices, except that a recall may disregard
/// its own edition. Keep a second distinct day for that case.
struct ConflictEvidence {
    private var copies: [ArchivedTopic] = []
    private var other: ArchivedTopic?

    var entries: [ArchivedTopic] { copies + [other].compactMap { $0 } }

    mutating func consider(_ entry: ArchivedTopic, for topic: Topic) {
        if topic.isNearDuplicate(of: entry.topic) {
            if copies.count < 2 && copies.first?.day != entry.day { copies.append(entry) }
        } else if other == nil && topic.sharesResearchLead(with: entry.topic) {
            other = entry
        }
    }
}
