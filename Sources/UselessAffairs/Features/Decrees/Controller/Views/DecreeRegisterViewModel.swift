import Foundation

struct DecreeRegisterViewModel: Encodable, Sendable {
    let navigation = SiteSection.decrees.navigation

    let metadata: PageMetadata
    let entries: [RegisterCard]
    let search: String?
    let searchLimit = DecreeSearch.maximumLength
    let total: Int
    let isEmpty: Bool
    let isArchive: Bool
    let pagination: RegisterPagination?

    init(_ page: DecreePage, search: DecreeSearch?, replayLinks: [Int: String]) {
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
        pagination = RegisterPagination(
            label: "Decree pages", number: page.number, pageCount: page.pageCount, through: page.through
        ) { number, bound in
            SiteSection.register(page: number, through: bound, search: search?.text)
        }
        entries = page.entries.map { entry in
            let outcome = entry.content?.disposition ?? "Archive entry"
            let cost = entry.expenditure.map { " · " + ministerialAmount($0.total) } ?? ""
            let path = PublicRecordPath.decree(entry.publicationID)
            let links = (page.proceedings[entry.publicationID] ?? []).map { item -> RegisterCard.Link in
                switch item {
                case .citizen(let motion, let pending):
                    let name = motion == .appeal ? "Appeal" : "Clarification"
                    return .init(path: path + "#" + motion.rawValue, label: name + (pending ? " pending" : ""))
                case .review(let revision):
                    return .init(path: path + "#ex-officio-\(revision)", label: "Ex officio order")
                }
            }
            return RegisterCard(
                reference: entry.reference, title: entry.title, path: path,
                action: entry.content == nil ? "View entry" : "Read decree",
                status: outcome + cost, dateLabel: "Issued", date: entry.content?.issuedAt,
                replayLink: entry.content.flatMap { replayLinks[$0.day] }, related: links
            )
        }
        isEmpty = entries.isEmpty
    }
}
