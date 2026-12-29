import Fluent

final class ConsultationSchedule: Model, @unchecked Sendable {
    static let schema = "consultation_schedule"
    static let retryDelay: Double = 300
    @ID(custom: "day", generatedBy: .user) var id: Int?
    @Field(key: "next_attempt") var nextAttempt: Double
    init() {}

    static func enqueue(_ poll: Consultation, on database: any Database) async throws {
        let entry = ConsultationSchedule()
        entry.id = poll.day
        entry.nextAttempt = poll.closes
        try await entry.create(on: database)
    }
}

struct CreateConsultationSchedule: AsyncMigration {
    func prepare(on database: any Database) async throws {
        try await database.schema(ConsultationSchedule.schema)
            .field("day", .int, .identifier(auto: false))
            .field("next_attempt", .double, .required)
            .create()

        // Include ballots opened before the upgrade, even if the Sprite slept
        // through their closing time. Never read the browser signing keys.
        var after: Int?
        while true {
            let query = ConsultationRecord.query(on: database).field(\.$id).field(\.$poll)
            if let after { query.filter(\.$id > after) }
            let batch = try await query.sort(\.$id, .ascending).limit(64).all()
            for row in batch {
                try await ConsultationSchedule.enqueue(row.poll, on: database)
                after = try row.requireID()
            }
            if batch.count < 64 { break }
        }
    }

    func revert(on database: any Database) async throws {
        try await database.schema(ConsultationSchedule.schema).delete()
    }
}
