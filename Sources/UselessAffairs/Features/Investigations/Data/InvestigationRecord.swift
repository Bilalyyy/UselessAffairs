import Fluent

// Mutable Fluent records stay inside the adapter and its transaction.
final class InvestigationRecord: Model, @unchecked Sendable {
    static let schema = "investigations"

    @ID(custom: "id", generatedBy: .user)
    var id: String?

    @Field(key: "snapshot")
    var snapshot: Investigation

    @Field(key: "progress")
    var progress: InvestigationProgress

    @OptionalField(key: "model_usage")
    var modelUsage: ModelUsage?

    @Field(key: "lease_token")
    var leaseToken: String

    @Field(key: "lease_until")
    var leaseUntil: Double

    init() {}
}
