import Fluent
import Foundation

final class MinisterialReviewRecord: Model, @unchecked Sendable {
    static let schema = "ministerial_reviews"
    @ID(custom: "ticket", generatedBy: .user) var id: UUID?
    @Field(key: "publication_id") var publicationID: Int
    @Field(key: "revision") var revision: Int
    @OptionalField(key: "related_id") var relatedID: Int?
    @Field(key: "attempts") var attempts: Int
    @Field(key: "busy_until") var busyUntil: Double
    @OptionalField(key: "closed_at") var closedAt: Double?
    @OptionalField(key: "resolution") var resolution: ReviewResolution?
    @OptionalField(key: "rejection") var rejection: ReviewRejection?
    @OptionalField(key: "pending") var pending: ReviewResolution?
    init() {}

    func close(_ result: ReviewResolution, at time: TimeInterval, on db: any Database) async throws {
        pending = nil
        rejection = nil
        resolution = result
        closedAt = time
        busyUntil = 0
        try await update(on: db)
    }
}

struct CreateMinisterialReviews: AsyncMigration {
    func prepare(on database: any Database) async throws {
        try await database.schema(MinisterialReviewRecord.schema)
            .field("ticket", .uuid, .identifier(auto: false), .references(AppointmentRecord.schema, "ticket"))
            .field("publication_id", .int, .required, .references(PublishedDecreeRecord.schema, "id"))
            .field("revision", .int, .required)
            .field("related_id", .int, .references(PublishedDecreeRecord.schema, "id"))
            .field("attempts", .int, .required)
            .field("busy_until", .double, .required)
            .field("closed_at", .double)
            .field("resolution", .json)
            .unique(on: "publication_id", "revision")
            .create()
    }

    func revert(on database: any Database) async throws {
        try await database.schema(MinisterialReviewRecord.schema).delete()
    }
}

struct AddReviewRejection: AsyncMigration {
    func prepare(on database: any Database) async throws {
        try await database.schema(MinisterialReviewRecord.schema).field("rejection", .string).update()
    }

    func revert(on database: any Database) async throws {
        try await database.schema(MinisterialReviewRecord.schema).deleteField("rejection").update()
    }
}
