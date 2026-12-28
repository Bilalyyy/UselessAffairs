import Foundation

struct ClosedBallot: Sendable {
    let matters: Int
    let accepted: Int
}

protocol ClosedBallotReader: Sendable {
    func result(day: Int, at date: Date) async throws -> ClosedBallot?
}

struct RefinementReport: Sendable {
    let year: Int
    let referred: Int
    let adopted: Int
    let retained: Int
    let commitments: Int
}

protocol RefinementReportReader: Sendable {
    func annualReport(at date: Date) async throws -> RefinementReport?
}

struct MinistryCase: Sendable {
    let publicationID: Int
    let day: Int
    let question: String
    let ballot: ClosedBallot?
    let sources: Int
    let outcome: Decree.Outcome
    let commitments: CaseExpenditure?

    var reference: String { PublishedDecree.reference(for: day) }
}

struct ReadMinistry: Sendable {
    let decrees: any PublishedDecreeReader
    let ballots: any ClosedBallotReader
    let treasury: any CaseExpenditureReader
    let refinements: any RefinementReportReader

    // Only an issued decree can identify a case for the public directory.
    // Never substitute a more recent ballot, private investigation or draft.
    func latestCase(at date: Date) async throws -> MinistryCase? {
        guard let publication = try await decrees.latest(limit: 1).first,
              let decree = publication.content, let id = publication.investigationID else {
            return nil
        }
        // A report must have been final by publication and still be public now.
        let ballot = try await ballots.result(day: decree.day, at: min(date, decree.issuedAt))
        let commitments = try await treasury.expenditures(for: [id])[id]
        return MinistryCase(
            publicationID: publication.publicationID, day: decree.day, question: publication.title, ballot: ballot,
            sources: decree.sources.count, outcome: decree.outcome,
            commitments: commitments
        )
    }
}
