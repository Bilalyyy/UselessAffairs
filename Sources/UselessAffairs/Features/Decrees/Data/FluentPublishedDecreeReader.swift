import Fluent

struct FluentPublishedDecreeReader: PublishedDecreeReader {
    let database: any Database

    func latest(limit: Int) async throws -> [PublishedDecree] {
        try await PublishedDecreeRecord.query(on: database)
            .sort(\.$id, .descending)
            .limit(limit)
            .all()
            .map { PublishedDecree(reference: $0.reference, title: $0.title, content: $0.content) }
    }
}
