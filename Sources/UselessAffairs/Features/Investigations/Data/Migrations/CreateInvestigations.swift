import Fluent

struct CreateInvestigations: AsyncMigration {
    func prepare(on database: any Database) async throws {
        try await database.schema(InvestigationRecord.schema)
            .field("id", .string, .identifier(auto: false))
            .field("snapshot", .json, .required)
            .field("progress", .json, .required)
            .field("lease_token", .string, .required)
            .field("lease_until", .double, .required)
            .create()
    }

    func revert(on database: any Database) async throws {
        try await database.schema(InvestigationRecord.schema).delete()
    }
}
