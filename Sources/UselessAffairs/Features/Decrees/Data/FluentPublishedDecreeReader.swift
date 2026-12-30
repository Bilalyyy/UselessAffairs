import Fluent
import FluentSQLiteDriver
import Foundation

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

    func page(_ number: Int, through: Int?, search: DecreeSearch?) async throws -> DecreePage? {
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
                return DecreePage(number: 1, pageCount: 1, total: 0, through: nil, hasNewerPublications: false, entries: [])
            }
            bound = latest
            hasNewerPublications = false
        }

        let query = PublishedDecreeRecord.query(on: database)
        if let search {
            // FTS rowids are publication IDs. Bound and order the index itself so SQLite
            // can walk matches newest first without sorting or collecting every ID.
            query.join(DecreeSearchHit.self, on: \PublishedDecreeRecord.$id == \DecreeSearchHit.$id)
                .filter(DecreeSearchHit.matching(search))
                .filter(DecreeSearchHit.self, \.$id <= bound)
                .sort(DecreeSearchHit.self, \.$id, .descending)
        } else {
            query.filter(\.$id <= bound).sort(\.$id, .descending)
        }
        let result = try await query.page(withIndex: number, size: DecreePage.size)
        guard number == 1 || !result.items.isEmpty else { return nil }
        var page = DecreePage(
            number: number, pageCount: result.metadata.pageCount, total: result.metadata.total, through: bound,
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

// Fluent requires a mutable ID. This read-only join never exposes a model instance.
private final class DecreeSearchHit: Model, @unchecked Sendable {
    static let schema = "decree_search"
    @ID(custom: "rowid") var id: Int?

    static func matching(_ search: DecreeSearch) -> DatabaseQuery.Filter {
        // SQL binding protects the statement. Quote each term separately so FTS5
        // treats operators as words and keeps hyphenated references together.
        let match = search.terms.map { term -> String in
            let literal = term.replacingOccurrences(of: "\"", with: "\"\"", options: .literal)
            let prefix = term.count >= 3 && term.allSatisfy(\.isLetter)
            return "\"\(literal)\"" + (prefix ? "*" : "")
        }.joined(separator: " ")
        let predicate: SQLQueryString = "\(ident: schema) MATCH \(bind: match)"
        return .custom(predicate)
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
