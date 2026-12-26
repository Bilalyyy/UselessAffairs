import Fluent

struct AddInvestigationUsage: AsyncMigration {
    func prepare(on database: any Database) async throws {
        // Existing offline cases have never consumed model resources.
        try await database.schema(InvestigationRecord.schema)
            .field("model_usage", .json)
            .update()
    }

    func revert(on database: any Database) async throws {
        try await database.schema(InvestigationRecord.schema)
            .deleteField("model_usage")
            .update()
    }
}
