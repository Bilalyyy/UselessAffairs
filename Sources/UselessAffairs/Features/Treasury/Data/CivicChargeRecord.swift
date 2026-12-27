import Fluent
import Foundation

// Keep civic services separate from numbered provider slots. This also lets
// the previous release read its reservation journal after a binary rollback.
final class CivicChargeRecord: Model, @unchecked Sendable {
    static let schema = "treasury_civic_charges"

    @ID(custom: "id", generatedBy: .database) var id: Int?
    @Field(key: "investigation_id") var investigationID: String
    @Field(key: "service") var service: CivicService
    @Field(key: "recorded_at") var recordedAt: Double
    @Field(key: "month") var month: Int
    @Field(key: "units") var units: Int
    @Field(key: "amount") var amount: Int

    init() {}
}

struct CreateCivicCharges: AsyncMigration {
    func prepare(on database: any Database) async throws {
        try await database.schema(CivicChargeRecord.schema)
            .field("id", .int, .identifier(auto: true))
            .field("investigation_id", .string, .required)
            .field("service", .string, .required)
            .field("recorded_at", .double, .required)
            .field("month", .int, .required)
            .field("units", .int, .required)
            .field("amount", .int, .required)
            .unique(on: "investigation_id", "service")
            .create()
    }

    func revert(on database: any Database) async throws {
        try await database.schema(CivicChargeRecord.schema).delete()
    }
}
