import Fluent

final class InvestigationIncidentRecord: Model, @unchecked Sendable {
    static let schema = "investigation_incidents"

    @ID(custom: "id", generatedBy: .database) var id: Int?
    @Field(key: "recorded_at") var recordedAt: Double
    @OptionalField(key: "day") var day: Int?
    @OptionalField(key: "step") var step: Int?
    @OptionalField(key: "planner") var planner: Int?
    @OptionalField(key: "action") var action: String?
    @Field(key: "stage") var stage: String
    @Field(key: "cause") var cause: String
    @Field(key: "switching_model") var switchingModel: Bool

    init() {}
}

struct CreateInvestigationIncidents: AsyncMigration {
    func prepare(on database: any Database) async throws {
        try await database.schema(InvestigationIncidentRecord.schema)
            .field("id", .int, .identifier(auto: true))
            .field("recorded_at", .double, .required)
            .field("day", .int)
            .field("step", .int)
            .field("planner", .int)
            .field("action", .string)
            .field("stage", .string, .required)
            .field("cause", .string, .required)
            .field("switching_model", .bool, .required)
            .create()
    }

    func revert(on database: any Database) async throws {
        try await database.schema(InvestigationIncidentRecord.schema).delete()
    }
}
