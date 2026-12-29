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

struct FluentConsultations: ConsultationReader, BallotWriter, DailyBallots {
    let database: any Database
    var noticeTarget: NoticeTarget? = nil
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
            guard edition.day == day,
                  let ids = edition.shortlist, !ids.isEmpty else { throw ConsultationError.unavailable }
            // A manual opening or a frozen slate can precede the scheduled worker.
            let previous = try await ParticipationRecord.clearAfterClosure(at: timestamp, on: db)
            if let previous, previous.closes > timestamp || previous.day >= day {
                throw ConsultationError.overlapping
            }
            if let origins = edition.stockOrigins {
                // Expiry limits new draws. An already frozen slate can cross
                // midnight, but must still clear every intervening ballot.
                guard let first = origins.map(\.day).min() else { throw ConsultationError.invalidSlate }
                let polls = try await ConsultationRecord.query(on: db).field(\.$poll)
                    .filter(\.$id >= first).filter(\.$id < day).all().map(\.poll)
                guard edition.canOpenStockDraw(after: polls) else { throw ConsultationError.invalidSlate }
            }
            let options = try ids.map { id in
                guard let topic = edition.topic(for: id) else { throw ConsultationError.invalidSlate }
                if topic.ballotOnly == true {
                    guard (try? topic.validate()) != nil, edition.screening(for: id) != nil else {
                        throw ConsultationError.invalidSlate
                    }
                }
                return BallotOption(id: id, question: topic.question, fictionalExhibit: topic.fictionalExhibit,
                                    admission: edition.admissions?[id]?.route, foundingReference: topic.foundingReference)
            }
            let deadline = try policy.deadline(at: timestamp, first: previous == nil)
            let row = ConsultationRecord()
            row.id = day
            row.poll = try Consultation(day: day, options: options, now: timestamp, closingAt: deadline)
            row.signingKey = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
            try await row.create(on: db)
            // Only a recorded consultation consumes a recall or a direct selection.
            record.slate = edition.slate
            try record.compact(for: row.poll)
            try await record.update(on: db)
            try await ConsultationSchedule.enqueue(row.poll, on: db)
            if row.poll.isOpen(at: timestamp) {
                try await FluentCommunicationOutbox.enqueue(
                    .opening(day: day), until: deadline, target: noticeTarget, on: db
                )
                try await FluentTreasury(database: db).post(
                    .opening, for: Investigation.id(forConsultation: day), at: Date(timeIntervalSince1970: timestamp)
                )
            }
            return row.poll
        }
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

    func archive(excluding day: Int, at time: TimeInterval) async throws -> [ConsultationListing] {
        // A single bounded read of the ballots, without their signing keys.
        try await ConsultationRecord.query(on: database).field(\.$poll)
            .filter(\.$id != day).sort(\.$id, .descending).limit(30).all()
            .map { ConsultationListing($0.poll, at: time) }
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
