import Foundation

struct DecreeRegisterViewModel: Encodable, Sendable {
    let navigation = SiteSection.decrees.navigation

    let metadata: PageMetadata
    struct Entry: Encodable, Sendable {
        let card: RegisterCard
        let proceedings: [Link]
    }

    struct Link: Encodable, Sendable {
        let path: String
        let label: String
    }

    let entries: [Entry]
    let search: String?
    let searchLimit = DecreeSearch.maximumLength
    let total: Int
    let isEmpty: Bool
    let isArchive: Bool
    let pagination: Pagination?

    struct Pagination: Encodable, Sendable {
        let number: Int
        let pageCount: Int
        let newer: String?
        let older: String?

        init?(_ page: DecreePage, search: String?) {
            guard page.pageCount > 1, let bound = page.through else { return nil }
            func link(_ number: Int) -> String {
                SiteSection.register(page: number, through: bound, search: search)
            }
            number = page.number
            pageCount = page.pageCount
            newer = number > 1 ? link(number - 1) : nil
            older = number < pageCount ? link(number + 1) : nil
        }
    }

    init(_ page: DecreePage, search: DecreeSearch?) {
        self.search = search?.text
        total = page.total
        let suffix = page.number > 1 ? " · Page \(page.number)" : ""
        let title = search == nil ? "Register of Decrees" : "Search results · Register of Decrees"
        metadata = PageMetadata(
            title + suffix,
            description: "Browse ministerial rulings, the arguments heard, cited sources and recorded costs.",
            path: SiteSection.register(page: search == nil && page.number > 1 ? page.number : nil)
        )
        isArchive = page.number > 1 || page.hasNewerPublications
        pagination = Pagination(page, search: self.search)
        entries = page.entries.map { entry in
            let outcome = entry.content?.disposition ?? "Archive entry"
            let cost = entry.expenditure.map { " · " + ministerialAmount($0.total) } ?? ""
            let card = RegisterCard(
                reference: entry.reference, title: entry.title, path: PublicRecordPath.decree(entry.publicationID),
                action: entry.content == nil ? "View entry" : "Read decree",
                status: outcome + cost, dateLabel: "Issued", date: entry.content?.issuedAt
            )
            let links = (page.proceedings[entry.publicationID] ?? []).map { item -> Link in
                switch item {
                case .citizen(let motion, let pending):
                    let name = motion == .appeal ? "Appeal" : "Clarification"
                    return Link(path: card.path + "#" + motion.rawValue, label: name + (pending ? " pending" : ""))
                case .review(let revision):
                    return Link(path: card.path + "#ex-officio-\(revision)", label: "Ex officio order")
                }
            }
            return Entry(card: card, proceedings: links)
        }
        isEmpty = entries.isEmpty
    }
}
