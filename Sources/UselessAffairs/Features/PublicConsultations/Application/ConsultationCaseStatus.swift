/// A closed poll can be awaiting its first sitting, under examination or
/// between sittings. Only a public register entry can certify publication.
enum ConsultationCaseStatus: Sendable, Equatable {
    case awaitingReferral, sealed
    case suspended(examined: Bool)
    case referred(lastActivity: TreasuryResource?, pause: Pause?, nextReview: Double? = nil)
    case published(publicationID: Int)

    // Only public categories cross the boundary. A retry is not necessarily a budget issue.
    enum Pause: Sendable, Equatable {
        case nextSitting, sittingAllowance(until: Sitting), dailyAllowance, rateLimit, duplicateSearch, proceduralReview
    }
}

protocol ConsultationCaseReader: Sendable {
    func status(for day: Int, at time: Double) async throws -> ConsultationCaseStatus?
}
