import Fluent

/// One exceptional decision at most per date, even before publication.
final class OpenDecisionDay: Model, @unchecked Sendable {
    static let schema = "open_decision_days"
    @ID(custom: "day", generatedBy: .user) var id: Int?
    init() {}
}

struct CreateOpenDecisionDays: AsyncMigration {
    func prepare(on database: any Database) async throws {
        try await database.schema(OpenDecisionDay.schema)
            .field("day", .int, .identifier(auto: false)).create()
    }

    func revert(on database: any Database) async throws {
        try await database.schema(OpenDecisionDay.schema).delete()
    }
}
