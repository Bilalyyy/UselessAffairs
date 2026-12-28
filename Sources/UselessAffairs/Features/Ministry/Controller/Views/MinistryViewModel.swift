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
    let directory = MinistryDirectory()
    let reference: String?
    let decreeLink: String?
    let question: String?
    let reportLink: String?
    let figures: [Figure]
    let reportYear: Int?
    let refinements: [Figure]

    init(_ latest: MinistryCase?, report: RefinementReport? = nil) {
        reportYear = report?.year
        refinements = report.map { report in
            [
                Figure(label: "Matters referred", value: String(report.referred)),
                Figure(label: "Revisions adopted", value: String(report.adopted)),
                Figure(label: "Originals upheld", value: String(report.retained)),
                Figure(label: "No decision recorded", value: String(report.referred - report.adopted - report.retained)),
                Figure(label: "Recorded commitments", value: ministerialAmount(report.commitments)),
                Figure(label: "Practical benefit required", value: "None")
            ]
        } ?? []
        reference = latest?.reference
        // A saved link must still reach this decree after it leaves the first page.
        decreeLink = latest.map { PublicRecordPath.decree($0.publicationID) }
        question = latest?.question
        reportLink = latest.flatMap { $0.ballot == nil ? nil : PublicRecordPath.consultation($0.day) }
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
