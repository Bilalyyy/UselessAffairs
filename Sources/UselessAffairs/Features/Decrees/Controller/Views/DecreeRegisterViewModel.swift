import Foundation

struct DecreeRegisterViewModel: Encodable, Sendable {
    let navigation = SiteSection.decrees.navigation

    struct Entry: Encodable, Sendable {
        let reference: String
        let title: String
        let content: Content?
        let statement: Statement?
    }

    struct Statement: Encodable, Sendable {
        let selection: String?
        let consultation: String?
        let investigation: String?
        let publication: String?
        let total: String

        init(_ expenditure: CaseExpenditure) {
            selection = expenditure.selection.map(ministerialAmount)
            consultation = expenditure.consultation.map(ministerialAmount)
            investigation = expenditure.investigation.map(ministerialAmount)
            publication = expenditure.publication.map(ministerialAmount)
            total = ministerialAmount(expenditure.total)
        }
    }

    struct Content: Encodable, Sendable {
        let consultation: String
        let issued: String
        let decision: String
        let reason: String
        let debate: Debate?
        let conclusion: String
        let fictionalExhibit: String?
        let sourceHeading: String
        let sources: [Link]

        init(_ decree: Decree) {
            consultation = "/consultations/\(decree.day)"
            issued = decree.issuedAt.ISO8601Format()
            decision = decree.decision
            reason = decree.reason
            debate = decree.debate
            conclusion = switch decree.position {
            case .thesis: "Thesis upheld"
            case .antithesis: "Antithesis upheld"
            case .alternative: "Alternative ruling"
            case nil: "Determination withheld"
            }
            fictionalExhibit = decree.fictionalExhibit
            sourceHeading = decree.outcome == .ruling ? "Sources cited" : "Sources examined"
            sources = decree.sources.compactMap(Link.init)
        }
    }

    struct Link: Encodable, Sendable {
        let url: String
        let host: String

        init?(_ address: String) {
            guard let url = SearchSource.citationURL(address), let host = url.host else { return nil }
            self.url = url.absoluteString
            self.host = host
        }
    }

    let entries: [Entry]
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
        isArchive = page.number > 1 || page.hasNewerPublications
        pagination = Pagination(page)
        entries = page.entries.map {
            Entry(reference: $0.reference, title: $0.title, content: $0.content.map(Content.init),
                  statement: $0.expenditure.map(Statement.init))
        }
        isEmpty = entries.isEmpty
    }
}
