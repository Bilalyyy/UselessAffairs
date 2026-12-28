import Fluent

struct FluentPublicRecordIndex: PublicRecordIndex {
    let database: any Database

    func consultationDays(limit: Int) async throws -> [Int] {
        try await ConsultationRecord.query(on: database)
            .field(\.$id).sort(\.$id, .descending).limit(limit).all().map { try $0.requireID() }
    }

    func publicationIDs(limit: Int) async throws -> [Int] {
        try await PublishedDecreeRecord.query(on: database)
            .field(\.$id).sort(\.$id, .descending).limit(limit).all().map { try $0.requireID() }
    }
}
