import Fluent
import FluentSQLiteDriver
import Foundation

enum TopicIndex {
    enum Failure: Error { case requiresSQL }

    static func sql(on database: any Database) throws -> any SQLDatabase {
        guard let sql = database as? any SQLDatabase else { throw Failure.requiresSQL }
        return sql
    }

    // One bound JSON value keeps even a migration batch below SQLite's bind
    // limit. The ballot remains the only stored copy of the original dossier.
    static func insert(_ ballots: [TopicRecord], on database: any Database) async throws {
        struct Posting: Encodable {
            let day: Int
            let position: Int
            let terms: [String]
        }
        var rows: [Posting] = []
        for ballot in ballots {
            let day = try ballot.requireID()
            for (position, topic) in ballot.slate.enumerated() {
                rows.append(Posting(day: day, position: position, terms: TopicFingerprint(topic).terms))
            }
        }
        let payload = String(decoding: try JSONEncoder().encode(rows), as: UTF8.self)
        try await sql(on: database).raw("""
            INSERT INTO topic_postings(term, day, position)
            SELECT term.value, item.value ->> 'day', item.value ->> 'position'
            FROM json_each(\(bind: payload)) AS item, json_each(item.value, '$.terms') AS term
            """).run()
    }
}

struct CreateTopicIndex: AsyncMigration {
    func prepare(on database: any Database) async throws {
        try await database.transaction { db in
            let sql = try TopicIndex.sql(on: db)
            try await sql.raw("""
                CREATE TABLE topic_postings (
                    term TEXT NOT NULL, day INTEGER NOT NULL, position INTEGER NOT NULL,
                    PRIMARY KEY (term, day, position)
                ) WITHOUT ROWID
                """).run()

            // Older versions wrote provisional slates. Never index an unopened
            // selection, or decode the private edition of a quarantined case.
            var before = Int.max
            while true {
                try Task.checkCancellation()
                let batch = try await TopicRecord.query(on: db)
                    .join(ConsultationRecord.self, on: \TopicRecord.$id == \ConsultationRecord.$id)
                    .field(\.$id).field(\.$slate).filter(\.$id < before)
                    .sort(\.$id, .descending).limit(64).all()
                guard let last = batch.last else { break }
                try await TopicIndex.insert(batch, on: db)
                before = try last.requireID()
            }
        }
    }

    func revert(on database: any Database) async throws {
        try await TopicIndex.sql(on: database).raw("DROP TABLE topic_postings").run()
    }
}
