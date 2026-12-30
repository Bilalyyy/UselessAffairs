import Fluent
import Foundation

final class MinisterialReviewRecord: Model, @unchecked Sendable {
    static let schema = "ministerial_reviews"
    @ID(custom: "ticket", generatedBy: .user) var id: UUID?
    @Field(key: "publication_id") var publicationID: Int
    @Field(key: "revision") var revision: Int
    @OptionalField(key: "related_id") var relatedID: Int?
    @OptionalField(key: "related_revision") var relatedRevision: Int?
    @Field(key: "attempts") var attempts: Int
    @Field(key: "busy_until") var busyUntil: Double
    @OptionalField(key: "closed_at") var closedAt: Double?
    @OptionalField(key: "resolution") var resolution: ReviewResolution?
    @OptionalField(key: "rejection") var rejection: ReviewRejection?
    @OptionalField(key: "pending") var pending: ReviewResolution?
    init() {}

    static func publishedOrders(for id: Int, on db: any Database) async throws -> [RecordedReview] {
        try await query(on: db).field(\.$resolution).field(\.$closedAt).field(\.$revision)
            .filter(\.$publicationID == id).filter(\.$closedAt != nil)
            .sort(\.$revision).all().compactMap { row in
                guard case .issued(let order) = row.resolution, let time = row.closedAt else { return nil }
                return RecordedReview(revision: row.revision, recordedAt: Date(timeIntervalSince1970: time), order: order)
            }
    }

    // A refreshed comparison keeps its attempt budget but drops guidance
    // about passages that may no longer exist.
    func rejection(for comparison: RelatedReviewFile?) -> ReviewRejection? {
        (comparison?.revision ?? 0) == (relatedRevision ?? 0) ? rejection : nil
    }

    // Before the debit, check the proposed brief. From then on the stored
    // versions fence both the response and its eventual publication.
    func evidenceIsCurrent(for brief: ReviewBrief? = nil, on db: any Database) async throws -> Bool {
        func answerCount(_ id: Int) async throws -> Int {
            try await CitizenFilingRecord.query(on: db)
                .filter(\.$publicationID == id).filter(\.$answer != nil).count()
        }
        if let brief, brief.related?.publicationID != relatedID { return false }
        guard try await answerCount(publicationID) == (brief?.revision ?? revision) else { return false }
        guard let relatedID else { return true }
        let orders = try await Self.publishedOrders(for: relatedID, on: db)
        // A sealed legacy review only saw the original decree.
        let expected = brief?.related?.revision ?? relatedRevision ?? 0
        return try await answerCount(relatedID) + orders.count == expected
    }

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

struct AddRelatedReviewRevision: AsyncMigration {
    func prepare(on database: any Database) async throws {
        try await database.schema(MinisterialReviewRecord.schema).field("related_revision", .int).update()
    }

    func revert(on database: any Database) async throws {
        try await database.schema(MinisterialReviewRecord.schema).deleteField("related_revision").update()
    }
}
