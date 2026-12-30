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

    func availableComparison(on db: any Database) async throws -> PublishedDecree? {
        guard let relatedID, relatedID != publicationID,
              let decree = try await FluentPublishedDecreeReader(database: db).publication(id: relatedID),
              decree.content != nil else { return nil }
        return decree
    }

    // A refreshed comparison keeps its attempt budget but drops guidance
    // about passages that may no longer exist.
    func rejection(for comparison: RelatedReviewFile?) -> ReviewRejection? {
        matches(comparison) ? rejection : nil
    }

    private func matches(_ comparison: RelatedReviewFile?) -> Bool {
        comparison?.publicationID == relatedID && (comparison?.revision ?? 0) == (relatedRevision ?? 0)
    }

    // Two workers may have prepared different comparisons for the same
    // attempt. Only the brief that obtained the reservation can report back.
    func reserved(_ brief: ReviewBrief) -> Bool {
        attempts > 0 && attempts == brief.attempt && revision == brief.revision && matches(brief.related)
    }

    // Before the debit, check the proposed brief. From then on the stored
    // versions fence both the response and its eventual publication.
    func evidenceIsCurrent(for brief: ReviewBrief? = nil, on db: any Database) async throws -> Bool {
        func answerCount(_ id: Int) async throws -> Int {
            try await CitizenFilingRecord.query(on: db)
                .filter(\.$publicationID == id).filter(\.$answer != nil).count()
        }
        guard try await answerCount(publicationID) == (brief?.revision ?? revision) else { return false }
        // A missing optional file can be omitted only in a newly prepared brief.
        // Once charged, losing it invalidates even a primary-only citation.
        let expectedID = if let brief { brief.related?.publicationID } else { relatedID }
        let availableID = try await availableComparison(on: db)?.publicationID
        guard availableID == expectedID else { return false }
        guard let relatedID = availableID else { return true }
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
