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
        let investigation: String?
        let total: String

        init(_ expenditure: CaseExpenditure) {
            selection = expenditure.selection.map(ministerialAmount)
            investigation = expenditure.investigation.map(ministerialAmount)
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

    init(_ decrees: [PublishedDecree]) {
        entries = decrees.map {
            Entry(reference: $0.reference, title: $0.title, content: $0.content.map(Content.init),
                  statement: $0.expenditure.map(Statement.init))
        }
        isEmpty = entries.isEmpty
    }
}
