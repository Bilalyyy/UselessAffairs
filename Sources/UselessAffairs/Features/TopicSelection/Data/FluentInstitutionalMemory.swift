import Fluent
import FluentSQLiteDriver
import Foundation
import NIOConcurrencyHelpers

extension FluentTopicStore {
    func latestPrecedent(before day: Int) async throws -> Int? {
        try await TopicRecord.query(on: database)
            .join(ConsultationRecord.self, on: \TopicRecord.$id == \ConsultationRecord.$id)
            .field(\.$id).filter(\.$id < day)
            .sort(\.$id, .descending).first()?.id
    }

    func recentHistory(before day: Int) async throws -> [ArchivedTopic] {
        let start = Sitting.day(of: day) - EditorialPolicy.rotationDays
        let rows = try await TopicRecord.query(on: database)
            .join(ConsultationRecord.self, on: \TopicRecord.$id == \ConsultationRecord.$id)
            .field(\.$id).field(\.$slate).filter(\.$id < day)
            .group(.or) { group in
                group.group(.and) {
                    $0.filter(\.$id >= start).filter(\.$id < Sitting.firstEdition(on: 0))
                }
                group.filter(\.$id >= Sitting.firstEdition(on: max(0, start)))
            }
            .sort(\.$id, .descending).all()
        return try rows.flatMap { row in
            let id = try row.requireID()
            return row.slate.map { ArchivedTopic(day: id, topic: $0) }
        }
    }

    func conflicts(for topics: [Topic], before day: Int) async throws -> [ArchivedTopic] {
        let evidence = try await lookup(topics, before: day, forReview: false, initial: ConflictEvidence()) {
            $0.consider($1, for: $2)
        }
        return evidence.flatMap(\.entries)
    }

    func matches(for topics: [Topic], before day: Int, excluding: ArchivedTopic? = nil) async throws -> [EditorialMatches] {
        try await lookup(topics, before: day, forReview: true, initial: EditorialMatches()) { matches, entry, topic in
            if let excluding, entry.day == excluding.day && entry.topic == excluding.topic { return }
            matches.consider(entry, for: topic)
        }
    }

    // Fluent cannot express a batch of differently weighted posting lists.
    // CROSS JOIN keeps the small input on the outside of the indexed term lookup.
    // Materialize only the small batch so SQLite groups integer weights and
    // thresholds without copying the probe JSON into every posting hit.
    private func lookup<Value: Sendable>(
        _ topics: [Topic], before day: Int, forReview: Bool, initial: Value,
        reduce: @escaping @Sendable (inout Value, ArchivedTopic, Topic) -> Void
    ) async throws -> [Value] {
        guard !topics.isEmpty else { return [] }
        let probes = topics.map { TopicFingerprint($0).probe(forReview: forReview) }
        let payload = String(decoding: try JSONEncoder().encode(probes), as: UTF8.self)
        let sql = try TopicIndex.sql(on: database)
        let query = sql.raw("""
            WITH probes AS MATERIALIZED (
                SELECT probe.key AS candidate, probe.value ->> 'required' AS required,
                       term.key AS term, term.value AS weight
                FROM json_each(\(bind: payload)) AS probe
                CROSS JOIN json_each(probe.value, '$.weights') AS term
            ), hits AS (
                SELECT q.candidate, p.day, p.position
                FROM probes AS q CROSS JOIN topic_postings AS p
                WHERE p.term = q.term AND p.day < \(bind: day)
                GROUP BY q.candidate, p.day, p.position
                HAVING sum(q.weight) >= max(q.required)
            )
            SELECT h.candidate, h.day, json_extract(t.slate, '$[' || h.position || ']') AS topic
            FROM hits AS h JOIN topic_editions AS t ON t.day = h.day
            ORDER BY h.day DESC, h.position ASC
            """)
        // SQLKit's streaming callback cannot throw. Propagate the first decoding
        // error instead of treating a damaged precedent as an empty search.
        let state = NIOLockedValueBox((values: Array(repeating: initial, count: topics.count), error: (any Error)?.none))
        try Task.checkCancellation()
        try await query.run { row in
            state.withLockedValue { result in
                guard result.error == nil else { return }
                do {
                    let index = try row.decode(column: "candidate", as: Int.self)
                    guard topics.indices.contains(index) else { throw EditorialError.invalidOutput }
                    let day = try row.decode(column: "day", as: Int.self)
                    let json = try row.decode(column: "topic", as: String.self)
                    let topic = try JSONDecoder().decode(Topic.self, from: Data(json.utf8))
                    reduce(&result.values[index], ArchivedTopic(day: day, topic: topic), topics[index])
                } catch {
                    result.error = error
                }
            }
        }
        try Task.checkCancellation()
        return try state.withLockedValue {
            if let error = $0.error { throw error }
            return $0.values
        }
    }
}
