import Foundation

struct DecreeViewModel: Encodable, Sendable {
    let navigation = SiteSection.decrees.navigation
    let metadata: PageMetadata
    let reference: String
    let title: String
    let content: Content?
    let statement: Statement?
    let debateLinks: ReplayLinks.Debate?

    let proceedings: [ProceedingViewModel]

    init(_ entry: PublishedDecree, records: [CitizenProceeding] = [], reviews: [RecordedReview] = [],
         accepting: Bool = false, now: Date = Date(), debateLinks: ReplayLinks.Debate? = nil) {
        self.debateLinks = debateLinks
        proceedings = entry.content == nil ? [] : ProceedingViewModel.register(
            records, reviews: reviews, publicationID: entry.publicationID, accepting: accepting, now: now
        )
        metadata = PageMetadata(
            "\(entry.title) · \(entry.reference)",
            description: entry.content?.decision ?? "Archived title and reference of \(entry.reference).",
            path: PublicRecordPath.decree(entry.publicationID), article: true
        )
        reference = entry.reference
        title = entry.title
        content = entry.content.map(Content.init)
        statement = entry.expenditure.map(Statement.init)
    }

    struct Statement: Encodable, Sendable {
        let selection: String?
        let consultation: String?
        let investigation: String?
        let parliament: String?
        let publication: String?
        let total: String

        init(_ expenditure: CaseExpenditure) {
            selection = expenditure.selection.map(ministerialAmount)
            consultation = expenditure.consultation.map(ministerialAmount)
            investigation = expenditure.investigation.map(ministerialAmount)
            parliament = expenditure.parliament.map(ministerialAmount)
            publication = expenditure.publication.map(ministerialAmount)
            total = ministerialAmount(expenditure.total)
        }
    }

    struct Content: Encodable, Sendable {
        let consultation: String
        let issued: String
        let issuedOn: String
        let decision: String
        let reason: String
        let reply: String?
        let debate: Debate?
        let conclusion: String
        let fictionalExhibit: String?
        let sourceHeading: String
        let sources: [Link]
        let sourceNote: String?

        init(_ decree: Decree) {
            consultation = PublicRecordPath.consultation(decree.day)
            issued = decree.issuedAt.ISO8601Format()
            issuedOn = decree.issuedAt.formatted(Date.VerbatimFormatStyle.utcMinute)
            decision = decree.decision
            reason = decree.reason
            reply = decree.reply
            debate = decree.debate
            conclusion = decree.disposition
            fictionalExhibit = decree.fictionalExhibit
            sourceHeading = decree.outcome == .ruling ? "Sources cited" : "Sources examined"
            sources = decree.sources.compactMap(Link.init)
            sourceNote = sources.isEmpty && decree.debate != nil && decree.outcome == .ruling
                ? "No external authority is cited. The Ministry accepts full responsibility."
                : nil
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
}

extension Decree {
    var disposition: String {
        switch position {
        case .thesis: "Motion adopted"
        case .antithesis: "Opposition upheld"
        case .alternative: "Alternative ruling"
        case .open: "Ministerial abstention · Debate left open"
        case nil: outcome == .withheld ? "Determination withheld" : "Decree issued"
        }
    }
}
