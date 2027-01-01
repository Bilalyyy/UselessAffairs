#if os(macOS)
import Darwin
#endif
import Fluent
import FluentSQLiteDriver
import Foundation
import Testing
import VaporTesting
@testable import UselessAffairs

/// Opt in locally. Relative timings vary by machine and are not CI assertions.
struct TopicIndexScaleTests {
    private func reportPeakMemory(_ stage: String) {
        #if os(macOS)
        var usage = rusage()
        if getrusage(RUSAGE_SELF, &usage) == 0 {
            print("Peak process RSS after \(stage): \(usage.ru_maxrss / 1_048_576) MiB")
        }
        #endif
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["MUA_TEST_TOPIC_SCALE"] == "1"))
    func compareEightQuestionsAgainstOneHundredThousandCandidacies() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let db = app.db
            let sql = try TopicIndex.sql(on: db)
            let index = CreateTopicIndex()
            try await index.revert(on: db)
            // The migration reads only the public slate. Empty private payloads
            // make an accidental dependency on the rest of the dossier fail.
            try await sql.raw("""
                WITH RECURSIVE numbers(n) AS (
                    SELECT 0 UNION ALL SELECT n + 1 FROM numbers WHERE n < 100001
                )
                INSERT INTO topic_editions(day, edition, busy_until, slate)
                SELECT 2000000 + n / 3, '{}', 0, json_group_array(json_object(
                    'question', printf('May item%d reach%d room%d on date%d per permit%d?', n % 997, n % 43, n % 337, n, n % 137),
                    'ballotOnly', json('true'), 'subject', '', 'query', '', 'domain', '', 'angle', '', 'method', ''
                )) FROM numbers GROUP BY n / 3
                """).run()
            try await sql.raw("""
                INSERT INTO consultations(day, poll, signing_key) SELECT day, '{}', X'' FROM topic_editions
                """).run()
            let migration = try await ContinuousClock().measure { try await index.prepare(on: db) }
            let store = FluentTopicStore(database: db)
            let batch = (0..<8).map { i in
                Topic(ballotQuestion: "May item\(i) reach\(i) room\(i) on date\(i) per permit\(i)?")
            }
            reportPeakMemory("migration")
            let start = ContinuousClock.now
            let indexed = try await store.matches(for: batch, before: 2_033_334)
            let lookup = start.duration(to: .now)
            reportPeakMemory("lookup")
            let scan = ContinuousClock.now
            // Mirror the previous read path, including its 64-edition pages.
            var history: [ArchivedTopic] = []
            var before = 2_033_334
            while true {
                let rows = try await TopicRecord.query(on: db)
                    .join(ConsultationRecord.self, on: \TopicRecord.$id == \ConsultationRecord.$id)
                    .field(\.$id).field(\.$slate).filter(\.$id < before)
                    .sort(\.$id, .descending).limit(64).all()
                for row in rows {
                    before = try row.requireID()
                    history += row.slate.map { ArchivedTopic(day: before, topic: $0) }
                }
                if rows.count < 64 { break }
            }
            #expect(history.count == 100_002)
            try #require(indexed.count == batch.count)
            for (topic, actual) in zip(batch, indexed) {
                let expected = EditorialMatches(for: topic, in: history)
                #expect(actual.nearCopy != nil)
                #expect(actual.references == expected.references)
            }
            reportPeakMemory("exhaustive search")
            print("Topic index backfill \(migration), lookup \(lookup), exhaustive \(scan.duration(to: .now))")
        }
    }
}
