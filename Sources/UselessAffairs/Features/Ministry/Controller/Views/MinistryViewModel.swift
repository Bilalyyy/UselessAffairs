import Foundation

struct MinistryViewModel: Encodable, Sendable {
    struct Figure: Encodable, Sendable {
        let label: String
        let value: String
    }

    let metadata = PageMetadata(
        "The Ministry", description: "Meet the offices of a fictional ministry that investigates absurd questions, holds public votes and issues formal decrees.",
        path: "/"
    )
    let navigation = SiteSection.ministry.navigation
    let directory: MinistryDirectory?
    var activity: MinistryActivityViewModel?
    let reference: String?
    let decreeLink: String?
    let replayLink: String?
    let question: String?
    let reportLink: String?
    let figures: [Figure]
    let expenditureNote: String?

    init(_ latest: MinistryCase?, replayLink: String? = nil, includeDirectory: Bool = true) {
        directory = includeDirectory ? MinistryDirectory() : nil
        reference = latest?.reference
        // A saved link must still reach this decree after it leaves the first page.
        decreeLink = latest.map { PublicRecordPath.decree($0.publicationID) }
        self.replayLink = replayLink
        question = latest?.question
        reportLink = latest.flatMap { $0.ballot == nil ? nil : PublicRecordPath.consultation($0.day) }
        expenditureNote = latest?.commitments.flatMap(Self.additionalChargesNote)
        guard let latest else {
            figures = [
                Figure(label: "Proposals per round", value: String(TopicEdition.batchSize)),
                Figure(label: "Ballot places", value: String(TopicEdition.ballotSize)),
                Figure(label: "Research allowance per case", value: ministerialAmount(CaseExpenditure.researchCeiling))
            ]
            return
        }
        var facts: [Figure] = []
        if let ballot = latest.ballot {
            facts.append(Figure(label: "Matters on ballot", value: String(ballot.matters)))
            facts.append(Figure(label: "Ballots accepted", value: String(ballot.accepted)))
        }
        let label = latest.outcome == .ruling ? "Sources cited" : "Sources examined"
        facts.append(Figure(label: label, value: String(latest.sources)))
        if let spending = latest.commitments {
            if spending.hasReservations {
                facts.append(Figure(label: "Ministerial deliberations", value: ministerialAmount(spending.ministerialDeliberations)))
                facts.append(Figure(label: "Research expenditure", value: ministerialAmount(spending.searches.amount)))
            }
            facts.append(Figure(label: "Total expenditure", value: ministerialAmount(spending.total)))
        }
        figures = facts
    }

    private static func additionalChargesNote(_ expenditure: CaseExpenditure) -> String? {
        let charges = [
            expenditure.parliament.map { "\(ministerialAmount($0)) for parliamentary proceedings" },
            expenditure.consultation.map { "\(ministerialAmount($0)) in electoral expenses" },
            expenditure.publication.map { "\(ministerialAmount($0)) in publication costs" }
        ].compactMap { $0 }
        guard !charges.isEmpty else { return nil }
        return "Includes \(charges.formatted(.list(type: .and).locale(Locale(identifier: "en_US"))))."
    }
}
