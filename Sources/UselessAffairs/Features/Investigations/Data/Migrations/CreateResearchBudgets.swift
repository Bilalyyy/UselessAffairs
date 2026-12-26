import Fluent

final class ResearchBudgetRecord: Model, @unchecked Sendable {
    static let schema = "research_budgets"

    @ID(custom: "month", generatedBy: .user) var id: Int?
    @Field(key: "ledger") var ledger: ResearchBudget

    init() {}
}

struct CreateResearchBudgets: AsyncMigration {
    func prepare(on database: any Database) async throws {
        try await database.schema(ResearchBudgetRecord.schema)
            .field("month", .int, .identifier(auto: false))
            .field("ledger", .json, .required)
            .create()
    }

    func revert(on database: any Database) async throws {
        try await database.schema(ResearchBudgetRecord.schema).delete()
    }
}
