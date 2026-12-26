import Fluent

struct CreatePublishedDecrees: AsyncMigration {
    func prepare(on database: any Database) async throws {
        try await database.schema(PublishedDecreeRecord.schema)
            .field("id", .int, .identifier(auto: true))
            .field("reference", .string, .required)
            .field("title", .string, .required)
            .unique(on: "reference")
            .create()
    }

    func revert(on database: any Database) async throws {
        try await database.schema(PublishedDecreeRecord.schema).delete()
    }
}
