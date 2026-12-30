import Fluent

struct FluentPublishedDecreeReader: PublishedDecreeReader, DecreePageReader {
    let database: any Database

    func publication(id: Int) async throws -> PublishedDecree? {
        try await PublishedDecreeRecord.find(id, on: database).map(PublishedDecree.init)
    }

    func latest(limit: Int) async throws -> [PublishedDecree] {
        try await PublishedDecreeRecord.query(on: database)
            .sort(\.$id, .descending)
            .limit(limit)
            .all()
            .map(PublishedDecree.init)
    }

    func page(_ number: Int, through: Int?) async throws -> DecreePage? {
        // Fluent computes its range by multiplying the requested page and size.
        guard (1...(Int.max / DecreePage.size)).contains(number) else { return nil }

        // The register is append-only. Pin the highest ID before counting so
        // a concurrent publication cannot shift either this page or its links.
        let bound: Int
        let hasNewerPublications: Bool
        if let through {
            // IDs can have gaps. Check the exact publication and look one ID
            // ahead for the link back to the current register in the same read.
            let anchors = try await PublishedDecreeRecord.query(on: database)
                .field(\.$id).filter(\.$id >= through)
                .sort(\.$id, .ascending).limit(2).all()
            guard anchors.first?.id == through else { return nil }
            bound = through
            hasNewerPublications = anchors.count > 1
        } else {
            let latest: Int? = try await PublishedDecreeRecord.query(on: database).max(\.$id)
            guard let latest else {
                guard number == 1 else { return nil }
                return DecreePage(number: 1, pageCount: 1, through: nil, hasNewerPublications: false, entries: [])
            }
            bound = latest
            hasNewerPublications = false
        }

        let result = try await PublishedDecreeRecord.query(on: database)
            .filter(\.$id <= bound)
            .sort(\.$id, .descending)
            .page(withIndex: number, size: DecreePage.size)
        guard !result.items.isEmpty else { return nil }
        var page = DecreePage(
            number: number, pageCount: result.metadata.pageCount, through: bound,
            hasNewerPublications: hasNewerPublications, entries: try result.items.map(PublishedDecree.init)
        )
        // Batch by page, including pending citizen business. A review is public
        // only after an order has actually entered the register.
        let ids = page.entries.filter { $0.content != nil }.map(\.publicationID)
        guard !ids.isEmpty else { return page }
        let citizens = try await CitizenFilingRecord.query(on: database)
            .field(\.$publicationID).field(\.$motion).field(\.$closedAt)
            .filter(\.$publicationID ~~ ids).sort(\.$motion).all()
        for row in citizens {
            page.proceedings[row.publicationID, default: []].append(.citizen(row.motion, pending: row.closedAt == nil))
        }
        let reviews = try await MinisterialReviewRecord.query(on: database)
            .field(\.$publicationID).field(\.$revision).field(\.$resolution)
            .filter(\.$publicationID ~~ ids).filter(\.$closedAt != nil).sort(\.$revision).all()
        for row in reviews {
            guard case .issued = row.resolution else { continue }
            page.proceedings[row.publicationID, default: []].append(.review(revision: row.revision))
        }
        return page
    }
}

extension PublishedDecree {
    init(_ record: PublishedDecreeRecord) throws {
        self.init(
            publicationID: try record.requireID(), reference: record.reference,
            title: record.title, content: record.content
        )
    }
}
