import Foundation

enum ConsultationArchive: Sendable {
    /// The index already shows the latest ballot and, when available, the preceding case.
    case before(Int)
    /// An individual report can link to newer ballots as well as older ones.
    case excluding(Int)
}

struct ConsultationPage: Sendable {
    static let size = 5
    static let empty = Self(number: 1, pageCount: 1, through: nil, hasNewer: false, entries: [])

    let number: Int
    let pageCount: Int
    let through: Int?
    let hasNewer: Bool
    let entries: [ConsultationListing]
}

protocol ConsultationRegisterReader: ConsultationReader, LatestBallotReader {
    func previous(before day: Int, at time: TimeInterval) async throws -> ConsultationListing?
    func archive(_ scope: ConsultationArchive, page: Int, through: Int?, at time: TimeInterval) async throws -> ConsultationPage?
}
