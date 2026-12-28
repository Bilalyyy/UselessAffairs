/// A closed poll can be awaiting its first sitting, under examination or
/// between sittings. Only a public register entry can certify publication.
enum ConsultationCaseStatus: Sendable, Equatable {
    case awaitingReferral
    case underExamination
    case pending
    case published(publicationID: Int)
}

protocol ConsultationCaseReader: Sendable {
    func status(for day: Int, at time: Double) async throws -> ConsultationCaseStatus?
}
