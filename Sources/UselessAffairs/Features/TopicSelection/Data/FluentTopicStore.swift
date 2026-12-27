import Fluent
import Foundation

final class TopicRecord: Model, @unchecked Sendable {
    static let schema = "topic_editions"
    @ID(custom: "day", generatedBy: .user) var id: Int?
    @Field(key: "edition") var edition: TopicEdition
    @Field(key: "busy_until") var busyUntil: Double
    @Field(key: "slate") var slate: [Topic]
    init() {}
}

struct CreateTopicEditions: AsyncMigration {
    func prepare(on database: any Database) async throws {
        try await database.schema(TopicRecord.schema)
            .field("day", .int, .identifier(auto: false))
            .field("edition", .json, .required)
            .field("busy_until", .double, .required)
            .field("slate", .json, .required)
            .create()
    }

    func revert(on database: any Database) async throws {
        try await database.schema(TopicRecord.schema).delete()
    }
}

struct FluentTopicStore: TopicStore {
    let database: any Database
    var now: @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 }

    func load(day: Int) async throws -> TopicEdition {
        guard let record = try await TopicRecord.find(day, on: database) else { return TopicEdition(day: day) }
        guard record.busyUntil <= now() else { throw EditorialError.busy }
        return record.edition
    }

    func history(before day: Int) async throws -> [ArchivedTopic] {
        var before = day
        var result: [ArchivedTopic] = []
        while true {
            let batch = try await TopicRecord.query(on: database)
                .field(\.$id).field(\.$slate).filter(\.$id < before)
                .sort(\.$id, .descending).limit(64).all()
            for row in batch {
                before = try row.requireID()
                result += row.slate.map { ArchivedTopic(day: before, topic: $0) }
            }
            if batch.count < 64 { return result }
        }
    }

    // Reservations outlive the bounded HTTP call. A revision fences stale workers
    // after a crash, without keeping SQLite transactions open across the network.
    func reserve(_ edition: TopicEdition, search: Int?, quota: SearchQuota?) async throws -> TopicEdition {
        try await sqliteTransaction(on: database) { db in
            let timestamp = now()
            guard Int(timestamp / 86400) == edition.day else { throw EditorialError.staleEdition }
            let row = try await TopicRecord.find(edition.day, on: db) ?? TopicRecord()
            if row.id != nil {
                guard row.busyUntil <= timestamp, row.edition.revision == edition.revision,
                      row.edition.shortlist == nil else { throw EditorialError.busy }
            } else {
                guard edition.revision == 0 else { throw EditorialError.staleEdition }
                row.id = edition.day
                row.slate = []
            }
            var next = edition
            if let search {
                guard next.searchesUsed < TopicEdition.searchLimit, let quota else { throw InvestigationError.invalidQuota }
                _ = try await updateBudget(on: db, timestamp: timestamp) { budget, period in
                    // Screening still needs a model call to verify the sources. The shared
                    // daily ledger may have changed since the previous checkpoint.
                    guard budget.canCallModel else {
                        throw InvestigationError.modelBudgetExceeded
                    }
                    budget.reconcile(quota)
                    try budget.reserveSearch(period)
                }
                next.pendingSearch = search
            } else {
                guard next.attempts < TopicEdition.modelLimit else { throw EditorialError.exhausted }
                _ = try await updateBudget(on: db, timestamp: timestamp) { budget, _ in try budget.reserveModelCall() }
                next.attempts += 1
            }
            next.revision += 1
            row.edition = next
            row.busyUntil = timestamp + 150
            try await row.save(on: db)
            return next
        }
    }

    func save(_ edition: TopicEdition) async throws -> TopicEdition {
        try await sqliteTransaction(on: database) { db in
            guard let row = try await TopicRecord.find(edition.day, on: db),
                  row.edition.revision == edition.revision, row.edition.shortlist == nil else {
                throw EditorialError.staleEdition
            }
            var next = edition
            next.revision += 1
            row.edition = next
            row.slate = next.slate
            row.busyUntil = 0
            try await row.update(on: db)
            return next
        }
    }
}
