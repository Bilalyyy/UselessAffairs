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

    init() {}
}
