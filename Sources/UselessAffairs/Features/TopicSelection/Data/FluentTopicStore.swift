import Fluent
import Foundation

final class TopicRecord: Model, @unchecked Sendable {
    static let schema = "topic_editions"
    @ID(custom: "day", generatedBy: .user) var id: Int?
    @Field(key: "edition") var edition: TopicEdition
    @OptionalField(key: "archive_stage") var archiveStage: TopicArchiveStage?
    @Field(key: "busy_until") var busyUntil: Double
    @Field(key: "slate") var slate: [Topic]
    init() {}

    // Exclude quarantined payloads before Fluent decodes them. Published
    // ballots no longer have a schedule row and remain eligible for reuse.
    static func reusable(on db: any Database) -> QueryBuilder<TopicRecord> {
        query(on: db)
            .join(ConsultationSchedule.self, on: \TopicRecord.$id == \ConsultationSchedule.$id, method: .left)
            .group(.or) {
                $0.filter(ConsultationSchedule.self, \.$suspension == nil)
                    .filter(ConsultationSchedule.self, \.$suspension != .invalidRecord)
            }
    }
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
    var schedule: BallotSchedule = .duration

    func load(day: Int) async throws -> TopicEdition {
        guard let record = try await TopicRecord.find(day, on: database) else { return TopicEdition(day: day) }
        guard record.busyUntil <= now() else { throw EditorialError.busy }
        return record.edition
    }

    func foundingSeats(before day: Int) async throws -> Int {
        // A frozen shortlist alone must never advance the handover.
        let previous = try await TopicRecord.reusable(on: database)
            .join(ConsultationRecord.self, on: \TopicRecord.$id == \ConsultationRecord.$id)
            .field(\.$edition).filter(\.$id < day).sort(\.$id, .descending).first()
        return previous?.edition.nextFoundingSeats ?? TopicEdition.ballotSize
    }

    func history(before day: Int) async throws -> [ArchivedTopic] {
        var before = day
        var result: [ArchivedTopic] = []
        while true {
            // Older versions wrote provisional slates. Only a recorded consultation
            // makes them precedents, even before archive maintenance catches up.
            let batch = try await TopicRecord.query(on: database)
                .join(ConsultationRecord.self, on: \TopicRecord.$id == \ConsultationRecord.$id)
                .field(\.$id).field(\.$slate).filter(\.$id < before)
                .sort(\.$id, .descending).limit(64).all()
            for row in batch {
                before = try row.requireID()
                result += row.slate.map { ArchivedTopic(day: before, topic: $0) }
            }
            if batch.count < 64 { return result }
        }
    }

    private func validateSlot(_ day: Int, at timestamp: TimeInterval, on db: any Database) async throws {
        guard try schedule.window(at: timestamp).day == day else { throw EditorialError.staleEdition }
        if schedule == .sessions {
            let next = Sitting(at: timestamp).next
            guard next.start - timestamp >= Sitting.minimumVotingTime,
                  try await !FluentSessionAgenda.reserved(for: next, on: db) else {
                throw EditorialError.staleEdition
            }
        }
    }

    // Reservations outlive the bounded HTTP call. A revision fences stale workers
    // after a crash, without keeping SQLite transactions open across the network.
    func reserve(_ edition: TopicEdition) async throws -> TopicEdition {
        try await sqliteTransaction(on: database) { db in
            let timestamp = now()
            try await validateSlot(edition.day, at: timestamp, on: db)
            if schedule == .sessions, edition.callsNeeded > 1 {
                let agenda = FluentSessionAgenda(database: db, now: { timestamp })
                guard try await agenda.availableCalls() >= edition.callsNeeded else { throw InvestigationError.modelBudgetExceeded }
            }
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
            guard next.attempts < TopicEdition.modelLimit else { throw EditorialError.exhausted }
            try await updateBudget(on: db, timestamp: timestamp, .editorialCall(day: edition.day))
            next.attempts += 1
            next.revision += 1
            row.edition = next
            row.busyUntil = timestamp + 150
            try await row.save(on: db)
            return next
        }
    }

    func save(_ edition: TopicEdition) async throws -> TopicEdition {
        try await sqliteTransaction(on: database) { db in
            let row: TopicRecord
            if edition.revision == 0 {
                guard edition.attempts == 0, edition.isStockBallot else { throw EditorialError.staleEdition }
                try await validateSlot(edition.day, at: now(), on: db)
                guard try await TopicRecord.find(edition.day, on: db) == nil else { throw EditorialError.busy }
                row = TopicRecord()
                row.id = edition.day
            } else {
                guard let existing = try await TopicRecord.find(edition.day, on: db),
                      existing.edition.revision == edition.revision, existing.edition.shortlist == nil else {
                    throw EditorialError.staleEdition
                }
                row = existing
            }
            var next = edition
            next.revision += 1
            row.edition = next
            // The shortlist is resumable in the edition. Only opening the poll
            // writes its questions to the ballot archive.
            row.slate = []
            row.busyUntil = 0
            try await row.save(on: db)
            return next
        }
    }
}
