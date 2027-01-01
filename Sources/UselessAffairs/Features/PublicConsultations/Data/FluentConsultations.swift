import Crypto
import Fluent
import Foundation

final class ConsultationRecord: Model, @unchecked Sendable {
    static let schema = "consultations"
    @ID(custom: "day", generatedBy: .user) var id: Int?
    @Field(key: "poll") var poll: Consultation
    @Field(key: "signing_key") var signingKey: Data
    init() {}
}

// A per-edition pseudonym, with no address, candidate or timestamp attached.
final class ParticipationRecord: Model, @unchecked Sendable {
    static let schema = "participations"
    @ID(custom: "marker", generatedBy: .user) var id: String?
    init() {}

    // Ballots never overlap. Keep the check and deletion in the caller's write
    // transaction so a late worker cannot erase a newer ballot's markers.
    @discardableResult
    static func clearAfterClosure(at time: TimeInterval, on db: any Database) async throws -> Consultation? {
        let latest = try await ConsultationRecord.query(on: db).field(\.$poll)
            .sort(\.$id, .descending).first()?.poll
        if let latest, time >= latest.closes {
            try await query(on: db).delete()
        }
        return latest
    }
}

struct CreateConsultations: AsyncMigration {
    func prepare(on database: any Database) async throws {
        try await database.schema(ConsultationRecord.schema)
            .field("day", .int, .identifier(auto: false))
            .field("poll", .json, .required)
            .field("signing_key", .data, .required).create()
        try await database.schema(ParticipationRecord.schema)
            .field("marker", .string, .identifier(auto: false)).create()
    }

    func revert(on database: any Database) async throws {
        try await database.schema(ParticipationRecord.schema).delete()
        try await database.schema(ConsultationRecord.schema).delete()
    }
}

struct FluentConsultations: ConsultationRegisterReader, BallotWriter, DailyBallots {
    let database: any Database
    var now: @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 }

    func latestPoll() async throws -> Consultation? {
        try await ConsultationRecord.query(on: database).field(\.$poll)
            .sort(\.$id, .descending).first()?.poll
    }

    func openToday(day: Int, policy: ConsultationPolicy) async throws -> Consultation {
        try await open(day: day, policy: policy, requireToday: true)
    }

    func open(day: Int, policy: ConsultationPolicy) async throws -> Consultation {
        try await open(day: day, policy: policy, requireToday: false)
    }

    private func open(day: Int, policy: ConsultationPolicy, requireToday: Bool) async throws -> Consultation {
        try await sqliteTransaction(on: database) { db in
            let timestamp = now()
            if requireToday || policy.schedule == .sessions,
               try policy.schedule.window(at: timestamp).day != day {
                throw EditorialError.staleEdition
            }
            if let existing = try await ConsultationRecord.query(on: db).field(\.$poll)
                .filter(\.$id == day).first() { return existing.poll }
            guard let record = try await TopicRecord.find(day, on: db) else { throw ConsultationError.unavailable }
            let edition = record.edition
            guard edition.day == day else { throw ConsultationError.unavailable }
            // A manual opening or a frozen slate can precede the scheduled worker.
            let previous = try await ParticipationRecord.clearAfterClosure(at: timestamp, on: db)
            if let previous, previous.closes > timestamp || previous.day >= day {
                throw ConsultationError.overlapping
            }
            let options = try await validatedOptions(for: edition, latest: previous, on: db)
            let deadline = try policy.deadline(at: timestamp, first: previous == nil)
            let row = ConsultationRecord()
            row.id = day
            row.poll = try Consultation(day: day, options: options, now: timestamp, closingAt: deadline)
            row.signingKey = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
            try await row.create(on: db)
            // Only a recorded consultation consumes a recall or a direct selection.
            record.slate = edition.slate
            try await TopicIndex.insert([record], on: db)
            try record.compact(for: row.poll)
            try await record.update(on: db)
            try await ConsultationSchedule.enqueue(row.poll, on: db)
            if row.poll.isOpen(at: timestamp) {
                try await FluentTreasury(database: db).post(
                    .opening, for: Investigation.id(forConsultation: day), at: Date(timeIntervalSince1970: timestamp)
                )
            }
            return row.poll
        }
    }

    private func validatedOptions(for edition: TopicEdition, latest: Consultation?,
                                  on db: any Database) async throws -> [BallotOption] {
        var opening = try BallotOpening(edition)
        // Usually the latest poll was already reviewed. A legacy or delayed
        // selection can span many ballots, so bound each read under the lock.
        if let latest, latest.day >= opening.firstDay {
            try opening.check(latest)
            var before = latest.day
            let batchSize = 64
            while before > opening.firstDay {
                let rows = try await ConsultationRecord.query(on: db)
                    .field(\.$id).field(\.$poll).filter(\.$id >= opening.firstDay).filter(\.$id < before)
                    .sort(\.$id, .descending).limit(batchSize).all()
                for row in rows {
                    before = try row.requireID()
                    guard row.poll.day == before else { throw ConsultationError.invalidSlate }
                    try opening.check(row.poll)
                }
                if rows.count < batchSize { break }
            }
        }
        return try opening.validatedOptions()
    }

    func read(day: Int?) async throws -> ConsultationSnapshot? {
        let query = ConsultationRecord.query(on: database)
        if let day { query.filter(\.$id == day) }
        guard let row = try await query.sort(\.$id, .descending).first() else { return nil }
        return ConsultationSnapshot(poll: row.poll, key: row.signingKey)
    }

    func participated(_ marker: String) async throws -> Bool {
        try await ParticipationRecord.find(marker, on: database) != nil
    }

    func previous(before day: Int, at time: TimeInterval) async throws -> ConsultationListing? {
        try await ConsultationRecord.query(on: database).field(\.$poll)
            .filter(\.$id < day).sort(\.$id, .descending).first()
            .map { ConsultationListing($0.poll, at: time) }
    }

    func archive(
        _ scope: ConsultationArchive, page number: Int, through: Int?, at time: TimeInterval
    ) async throws -> ConsultationPage? {
        // Fluent multiplies the page number by the page size to compute the range.
        guard (1...(Int.max / ConsultationPage.size)).contains(number) else { return nil }
        let query = ConsultationRecord.query(on: database)
        switch scope {
        case .before(let day): query.filter(\.$id < day)
        case .excluding(let day): query.filter(\.$id != day)
        }

        guard let bound = try await query.registerBound(through: through) else {
            return number == 1 && through == nil ? .empty : nil
        }
        // Project only the ballot. Signing keys never enter the register.
        let result = try await query.field(\.$poll).filter(\.$id <= bound.id).sort(\.$id, .descending)
            .page(withIndex: number, size: ConsultationPage.size)
        guard !result.items.isEmpty else { return nil }
        return ConsultationPage(
            number: number, pageCount: result.metadata.pageCount, through: bound.id, hasNewer: bound.hasNewer,
            entries: result.items.map { ConsultationListing($0.poll, at: time) }
        )
    }

    func vote(day: Int, candidate: Int, marker: String) async throws -> VoteOutcome {
        try await sqliteTransaction(on: database) { db in
            guard let row = try await ConsultationRecord.find(day, on: db) else { throw ConsultationError.unavailable }
            let duplicate = try await ParticipationRecord.find(marker, on: db) != nil
            var poll = row.poll
            let outcome = try poll.cast(candidate, duplicate: duplicate, at: now())
            if outcome == .accepted {
                let participation = ParticipationRecord()
                participation.id = marker
                try await participation.create(on: db)
            }
            row.poll = poll
            try await row.update(on: db)
            return outcome
        }
    }
}
