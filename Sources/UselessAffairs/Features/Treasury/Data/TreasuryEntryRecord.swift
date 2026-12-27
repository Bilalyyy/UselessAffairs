import Fluent

// The journal has no update path. Only quota reservations append records.
final class TreasuryEntryRecord: Model, @unchecked Sendable {
    static let schema = "treasury_entries"

    @ID(custom: "id", generatedBy: .database) var id: Int?
    @Field(key: "investigation_id") var investigationID: String
    @Field(key: "number") var number: Int
    @Field(key: "recorded_at") var recordedAt: Double
    @Field(key: "month") var month: Int
    @Field(key: "day") var day: Int
    @Field(key: "slot") var slot: Int
    @Field(key: "phase") var phase: ExpenditurePhase
    @Field(key: "resource") var resource: TreasuryResource
    @Field(key: "amount") var amount: Int

    init() {}
}

struct CreateTreasuryEntries: AsyncMigration {
    func prepare(on database: any Database) async throws {
        try await database.schema(TreasuryEntryRecord.schema)
            .field("id", .int, .identifier(auto: true))
            .field("investigation_id", .string, .required)
            .field("number", .int, .required)
            .field("recorded_at", .double, .required)
            .field("month", .int, .required)
            .field("day", .int, .required)
            .field("slot", .int, .required)
            .field("phase", .string, .required)
            .field("resource", .string, .required)
            .field("amount", .int, .required)
            // The daily quota counter names one slot per resource across all cases.
            .unique(on: "month", "day", "resource", "slot")
            .unique(on: "investigation_id", "number")
            .create()
    }

    func revert(on database: any Database) async throws {
        try await database.schema(TreasuryEntryRecord.schema).delete()
    }
}
