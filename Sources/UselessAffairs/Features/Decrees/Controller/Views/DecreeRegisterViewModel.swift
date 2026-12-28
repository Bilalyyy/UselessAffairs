import Foundation

struct DecreeRegisterViewModel: Encodable, Sendable {
    let navigation = SiteSection.decrees.navigation

    let metadata: PageMetadata
    let entries: [RegisterCard]
    let isEmpty: Bool
    let isArchive: Bool
    let pagination: Pagination?

    struct Pagination: Encodable, Sendable {
        let number: Int
        let pageCount: Int
        let newer: String?
        let older: String?

        init?(_ page: DecreePage) {
            guard page.pageCount > 1, let bound = page.through else { return nil }
            func link(_ number: Int) -> String { SiteSection.register(page: number, through: bound) }
            number = page.number
            pageCount = page.pageCount
            newer = number > 1 ? link(number - 1) : nil
            older = number < pageCount ? link(number + 1) : nil
        }
    }

    init(_ page: DecreePage) {
        let suffix = page.number > 1 ? " · Page \(page.number)" : ""
        metadata = PageMetadata(
            "Register of Decrees" + suffix,
            description: "Browse ministerial rulings, the arguments heard, cited sources and recorded costs.",
            path: SiteSection.register(page: page.number > 1 ? page.number : nil)
        )
        isArchive = page.number > 1 || page.hasNewerPublications
        pagination = Pagination(page)
        entries = page.entries.map { entry in
            let outcome = entry.content?.disposition ?? "Archive entry"
            let cost = entry.expenditure.map { " · " + ministerialAmount($0.total) } ?? ""
            return RegisterCard(
                reference: entry.reference, title: entry.title, path: PublicRecordPath.decree(entry.publicationID),
                action: entry.content == nil ? "View entry" : "Read decree",
                status: outcome + cost, dateLabel: "Issued", date: entry.content?.issuedAt
            )
        }
        isEmpty = entries.isEmpty
    }
}
