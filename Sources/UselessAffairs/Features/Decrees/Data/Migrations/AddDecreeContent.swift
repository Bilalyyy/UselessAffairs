import Fluent

struct AddDecreeContent: AsyncMigration {
    func prepare(on database: any Database) async throws {
        // Preserve earlier title-only register entries.
        try await database.schema(PublishedDecreeRecord.schema).field("content", .json).update()
    }

    func revert(on database: any Database) async throws {
        try await database.schema(PublishedDecreeRecord.schema).deleteField("content").update()
    }
}
