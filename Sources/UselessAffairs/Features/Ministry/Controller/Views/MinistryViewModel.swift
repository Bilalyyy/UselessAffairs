struct MinistryViewModel: Encodable, Sendable {
    struct Figure: Encodable, Sendable {
        let label: String
        let value: String
    }

    let navigation = SiteSection.ministry.navigation
    let directory = MinistryDirectory()
    let day: Int?
    let reference: String?
    let decreeLink: String?
    let question: String?
    let hasReport: Bool
    let figures: [Figure]

    init(_ latest: MinistryCase?) {
        day = latest?.day
        reference = latest?.reference
        // A saved link must still reach this decree after it leaves the first page.
        decreeLink = latest.map { SiteSection.register(through: $0.publicationID) + "#" + $0.reference }
        question = latest?.question
        hasReport = latest?.ballot != nil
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
        if let commitments = latest.commitments {
            facts.append(Figure(label: "Deliberations reserved", value: String(commitments.deliberations)))
            facts.append(Figure(label: "Searches reserved", value: String(commitments.searches)))
            facts.append(Figure(label: "Recorded commitments", value: ministerialAmount(commitments.total)))
        }
        figures = facts
    }
}
