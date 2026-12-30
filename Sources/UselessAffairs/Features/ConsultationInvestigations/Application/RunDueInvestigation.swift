import Foundation

/// The retry deadline also identifies the claim. A late failure cannot suspend a newer attempt.
struct CaseClaim: Sendable {
    let day: Int
    let retryAt: TimeInterval
    let sealed: Bool
}

enum CaseSuspension: String, Codable, Sendable {
    case allowance, invalidRecord
}

protocol WinningCaseQueue: Sendable {
    func hasDueCase() async throws -> Bool
    func claimNext() async throws -> CaseClaim?
    func prepare(_ claim: CaseClaim) async throws -> WinningCase?
    func suspend(_ claim: CaseClaim, reason: CaseSuspension) async throws
    func finish(_ item: WinningCase) async throws
}

struct RunDueInvestigation: Sendable {
    let queue: any WinningCaseQueue
    var diagnostics = InvestigationDiagnostics()
    let makeRunner: @Sendable (WinningCase) throws -> RunInvestigation

    /// The operator command reports the original error. A scheduled wake can continue
    /// independent work after a diagnosed case failure. Storage errors still propagate.
    func callAsFunction(oneStep: Bool = false, pacedAt: TimeInterval? = nil,
                        scheduled: Bool = false) async throws -> InvestigationReport? {
        // Releasing one sealed decree does not take the new winner's turn.
        for _ in 0..<2 {
            try Task.checkCancellation()
            guard let claim = try await diagnostics.observe(.referral, { try await queue.claimNext() }) else { return nil }
            var trace = diagnostics
            trace.day = claim.day
            var readingRecord = true
            do {
                guard let item = try await trace.observe(.referral, { try await queue.prepare(claim) }) else {
                    if claim.sealed { continue }
                    return nil
                }
                readingRecord = false
                var runner = try await trace.observe(.setup) { try makeRunner(item) }
                runner.diagnostics = trace
                // One research decision includes the receipt for any search it requested.
                let firstReading = Sitting.isSession(item.day) && pacedAt.map { $0 < SittingClock(item.day).deliberation } == true
                let report = try await runner(item.seed, oneStep: oneStep || firstReading)
                if report.progress.isComplete {
                    try await trace.observe(.publication, step: report.progress.steps.count) {
                        try await queue.finish(item)
                    }
                }
                return report
            } catch {
                try Task.checkCancellation()
                switch error {
                case InvestigationError.caseBudgetExceeded, InvestigationError.stepLimitReached, InvestigationError.toolLimitReached:
                    try await queue.suspend(claim, reason: .allowance)
                case InvestigationError.invalidCheckpoint, ConsultationError.invalidSlate,
                     ConsultationError.unavailable, EditorialError.invalidOutput:
                    // Reject only an inconsistent stored file. A live checkpoint can
                    // lose a race (for example, with another case's abstention).
                    if readingRecord { try await queue.suspend(claim, reason: .invalidRecord) }
                case is InvestigationError, is any ModelRequestFailure:
                    // Shared quotas, contention and provider interruptions retain the retry deadline.
                    break
                default:
                    throw error
                }
                guard scheduled else { throw error }
                if !claim.sealed { return nil }
            }
        }
        return nil
    }
}
