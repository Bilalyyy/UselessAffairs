/// Only operational context belongs here. A ballot day is public, whereas
/// an arbitrary CLI investigation ID can contain a fingerprint of its input.
struct InvestigationDiagnostics: Sendable {
    enum Stage: String, Sendable {
        case referral, setup, acquisition, quota, reservation, planning, determination
        case validation, settlement, checkpoint, search, release, publication
    }

    struct Incident: Sendable {
        var stage: Stage
        var day: Int?
        var step: Int?
        var planner: Int?
        var action: InvestigationAction?
        var evidenceIssue: InvestigationProgress.EvidenceIssue?
        var switchingModel = false
    }

    var day: Int?
    var record: @Sendable (Incident, any Error) async -> Void = { _, _ in }

    /// The observer cannot replace the original failure or request a retry.
    func observe<T: Sendable>(
        _ stage: Stage, step: Int? = nil, action: InvestigationAction? = nil,
        _ operation: () async throws -> T
    ) async throws -> T {
        do {
            return try await operation()
        } catch {
            await record(Incident(stage: stage, day: day, step: step, action: action), error)
            throw error
        }
    }
}
