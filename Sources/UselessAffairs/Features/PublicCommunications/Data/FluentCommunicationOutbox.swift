import Fluent
import Foundation

final class CommunicationRecord: Model, @unchecked Sendable {
    static let schema = "public_communications"

    enum State: String, Codable, Sendable { case candidate, pending, reserved, drafted, submitted, expired }

    @ID(custom: "event_key", generatedBy: .user) var id: String?
    @Field(key: "event") var event: PressEvent
    @Field(key: "expires_at") var expiresAt: Double
    @Field(key: "next_check") var nextCheck: Double
    @Field(key: "failed_checks") var failedChecks: Int
    @Field(key: "state") var state: State
    @OptionalField(key: "channel") var channel: String?
    @OptionalField(key: "reserved_at") var reservedAt: Double?
    @OptionalField(key: "draft_id") var draftID: String?

    @OptionalField(key: "delivery_mode") var deliveryMode: CommunicationMode?
    @OptionalField(key: "post_id") var postID: String?

    var notice: PendingNotice {
        let target = channel.map { NoticeTarget(channel: $0, mode: deliveryMode ?? .draft) }
        return PendingNotice(event: event, target: target)
    }

    init() {}
}

struct CreatePublicCommunications: AsyncMigration {
    func prepare(on database: any Database) async throws {
        try await database.schema(CommunicationRecord.schema)
            .field("event_key", .string, .identifier(auto: false))
            .field("event", .json, .required)
            .field("expires_at", .double, .required)
            .field("next_check", .double, .required)
            .field("failed_checks", .int, .required)
            .field("state", .string, .required)
            .field("channel", .string)
            .field("reserved_at", .double)
            .field("draft_id", .string)
            .create()
    }

    func revert(on database: any Database) async throws {
        try await database.schema(CommunicationRecord.schema).delete()
    }
}

// Existing notices have no publication authorization, including pending retries.
struct AddCommunicationDelivery: AsyncMigration {
    func prepare(on database: any Database) async throws {
        try await database.transaction { db in
            try await db.schema(CommunicationRecord.schema).field("delivery_mode", .string).update()
            try await db.schema(CommunicationRecord.schema).field("post_id", .string).update()
        }
    }

    func revert(on database: any Database) async throws {
        try await database.transaction { db in
            try await db.schema(CommunicationRecord.schema).deleteField("post_id").update()
            try await db.schema(CommunicationRecord.schema).deleteField("delivery_mode").update()
        }
    }
}

struct FluentCommunicationOutbox: CommunicationOutbox {
    let database: any Database
    var schedule: GazetteSchedule = .daily

    // The producer owns the transaction. A rollback leaves no notice to dispatch.
    static func nominate(
        publicationID: Int, issuedAt: Date, target: NoticeTarget, on db: any Database
    ) async throws {
        let event = PressEvent.decree(publicationID: publicationID)
        let row = CommunicationRecord()
        row.id = event.key
        row.event = event
        row.channel = target.channel
        row.deliveryMode = target.mode
        row.expiresAt = issuedAt.timeIntervalSince1970 + GazetteCandidate.lifetime
        row.nextCheck = 0
        row.failedChecks = 0
        row.state = .candidate
        try await row.create(on: db)
    }

    func pending(at time: TimeInterval) async throws -> PendingNotice? {
        try await CommunicationRecord.query(on: database)
            .filter(\.$state == .pending).filter(\.$expiresAt <= time)
            .set(\.$state, to: .expired).update()
        // Unselected candidates have no delivery receipt to preserve.
        try await CommunicationRecord.query(on: database)
            .filter(\.$state == .candidate).filter(\.$expiresAt <= time).delete()
        return try await selectedNotice(at: time, on: database)?.notice
    }

    // A retry must still belong to an enabled edition, even after a configuration change.
    private func selectedNotice(at time: TimeInterval, on db: any Database) async throws -> CommunicationRecord? {
        guard let window = schedule.window(at: time),
              let edition = try await GazetteRecord.find(window.start, on: db),
              edition.completed, let id = edition.publicationID else { return nil }
        let event = PressEvent.decree(publicationID: id)
        guard let row = try await CommunicationRecord.find(event.key, on: db),
              row.state == .pending, row.event == event,
              row.nextCheck <= time, time < row.expiresAt else { return nil }
        return row
    }

    func deferVerification(of event: PressEvent, at time: TimeInterval) async throws {
        try await sqliteTransaction(on: database) { db in
            guard let row = try await selectedNotice(at: time, on: db), row.event == event else { return }
            row.nextCheck = time + PrepareCommunications.verificationDelay(after: row.failedChecks)
            row.failedChecks += 1
            try await row.update(on: db)
        }
    }

    func reserve(_ event: PressEvent, channel: String, mode: CommunicationMode, at time: TimeInterval) async throws -> Bool {
        try await sqliteTransaction(on: database) { db in
            // A different wake may have deferred verification or claimed this
            // event while the page check was in flight.
            guard let row = try await selectedNotice(at: time, on: db), row.event == event else { return false }
            // Recheck the grant in the same transaction that claims the notice.
            guard row.notice.deliveryMode(channel: channel, requested: mode) == mode else { return false }
            row.deliveryMode = mode
            row.state = .reserved
            row.channel = channel
            row.reservedAt = time
            try await row.update(on: db)
            return true
        }
    }

    func confirm(_ event: PressEvent, postID: String) async throws {
        try await sqliteTransaction(on: database) { db in
            guard let row = try await CommunicationRecord.find(event.key, on: db),
                  row.state == .reserved, let mode = row.deliveryMode else { throw CommunicationError.invalidReservation }
            switch mode {
            case .publish:
                row.postID = postID
                row.state = .submitted
            case .draft:
                row.draftID = postID
                row.state = .drafted
            }
            try await row.update(on: db)
        }
    }
}
