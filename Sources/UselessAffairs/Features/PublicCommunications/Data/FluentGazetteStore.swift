import Fluent
import Foundation

final class GazetteRecord: Model, @unchecked Sendable {
    static let schema = "gazette_editions"
    @ID(custom: "starts_at", generatedBy: .user) var id: Int?
    @Field(key: "completed") var completed: Bool
    @OptionalField(key: "publication_id") var publicationID: Int?
    init() {}
}

struct CreateGazetteEditions: AsyncMigration {
    func prepare(on database: any Database) async throws {
        try await database.transaction { db in
            try await db.schema(GazetteRecord.schema)
                .field("starts_at", .int, .identifier(auto: false))
                .field("completed", .bool, .required)
                .field("publication_id", .int, .references(PublishedDecreeRecord.schema, "id"))
                .unique(on: "publication_id").create()
            // A pending pre-upgrade notice was never chosen by the editor.
            // Preserve all receipts, including ambiguous delivery reservations.
            try await CommunicationRecord.query(on: db).filter(\.$state == .pending)
                .set(\.$state, to: .expired).update()
        }
    }

    func revert(on database: any Database) async throws {
        try await database.schema(GazetteRecord.schema).delete()
    }
}

struct FluentGazetteStore: GazetteStore {
    let database: any Database
    var now: @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 }

    func reserve(_ window: GazetteWindow, channel: String) async throws -> [GazetteCandidate] {
        try await sqliteTransaction(on: database) { db in
            let time = now()
            guard window.contains(time), try await GazetteRecord.find(window.start, on: db) == nil else { return [] }
            let rows = try await CommunicationRecord.query(on: db)
                .filter(\.$state == .candidate).filter(\.$channel == channel).filter(\.$expiresAt > time)
                .sort(\.$expiresAt, .descending).limit(GazetteCandidate.limit).all()
            let ids = rows.compactMap { row -> Int? in
                guard case .decree(let id) = row.event, row.id == row.event.key else { return nil }
                return id
            }
            // Leave enough released capacity for an inquiry and its ruling.
            guard !ids.isEmpty, try await FluentSessionAgenda.availableCalls(at: time, on: db) > 2 else { return [] }
            let candidates = try await PublishedDecreeRecord.query(on: db).filter(\.$id ~~ ids)
                .sort(\.$id, .descending).all().map(PublishedDecree.init).compactMap { GazetteCandidate($0, at: time) }
            guard !candidates.isEmpty else { return [] }
            // An interruption after this commit consumes the edition, just like a pass.
            let edition = GazetteRecord()
            edition.id = window.start
            edition.completed = false
            try await edition.create(on: db)
            try await updateBudget(on: db, timestamp: time, .gazette(start: window.start))
            return candidates
        }
    }

    func finish(_ window: GazetteWindow, choice: GazetteCandidate?, target: NoticeTarget) async throws -> Bool {
        try await sqliteTransaction(on: database) { db in
            let time = now()
            guard window.contains(time), let edition = try await GazetteRecord.find(window.start, on: db),
                  !edition.completed else { return false }
            if let choice {
                let event = PressEvent.decree(publicationID: choice.publicationID)
                guard let row = try await CommunicationRecord.find(event.key, on: db),
                      row.state == .candidate, row.event == event, row.channel == target.channel,
                      row.expiresAt > time else { return false }
                row.state = .pending
                row.expiresAt = min(row.expiresAt, window.end)
                if target.mode == .draft { row.deliveryMode = .draft }
                try await row.update(on: db)
                edition.publicationID = choice.publicationID
            }
            edition.completed = true
            try await edition.update(on: db)
            return choice != nil
        }
    }
}
