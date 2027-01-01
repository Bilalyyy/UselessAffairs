import Fluent

// Fluent requires mutable fields. Only immutable snapshots leave the adapter.
final class PublishedDecreeRecord: Model, @unchecked Sendable {
    static let schema = "published_decrees"

    @ID(custom: "id", generatedBy: .database)
    var id: Int?

    @Field(key: "reference")
    var reference: String

    @Field(key: "title")
    var title: String

    @OptionalField(key: "content")
    var content: Decree?

    // The consultation number identifies the case, not the register's numeric primary key.
    static func publicationID(for day: Int, on db: any Database) async throws -> Int? {
        try await query(on: db).field(\.$id)
            .filter(\.$reference == PublishedDecree.reference(for: day)).first()?.requireID()
    }

    init() {}
}
