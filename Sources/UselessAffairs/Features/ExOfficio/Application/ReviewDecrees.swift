import Foundation

/// Only issued orders enter the public register. Keep genuine dismissals
/// distinct from stale work or provider failures in the private docket.
enum ReviewResolution: Codable, Equatable, Sendable {
    case issued(ReviewOrder)
    case noGrounds(reason: String?)
    case failed
    case superseded
}

protocol ReviewDocket: Sendable {
    func schedule(for sitting: Sitting) async throws -> Bool
    func next() async throws -> ReviewBrief?
    func reserve(_ brief: ReviewBrief) async throws -> Bool
    func recordRejection(_ rejection: ReviewRejection, for brief: ReviewBrief) async throws -> Bool
    func finish(_ brief: ReviewBrief, resolution: ReviewResolution, publishAt: TimeInterval?) async throws -> Bool
}

enum ReviewRecommendation: Sendable {
    case issue(ReviewFinding)
    case noGrounds(reason: String?)

    static let dismissalLimit = 1_200
}

protocol ReviewDesk: Sendable {
    func examine(_ brief: ReviewBrief) async throws -> ReviewRecommendation
}

struct ReviewDecrees: Sendable {
    static let maximumAttempts = 3
    enum Outcome: Sendable { case published, sealed, noGrounds, deferred, unresolved }
    let docket: any ReviewDocket
    let makeDesk: @Sendable (Int) throws -> any ReviewDesk

    func callAsFunction(pacedBy now: (@Sendable () -> TimeInterval)? = nil) async throws -> Outcome? {
        guard let brief = try await docket.next() else { return nil }
        let clock = SittingClock(brief.sitting)
        if let now, now() < clock.examination { return nil }
        if brief.attempt > Self.maximumAttempts {
            return try await docket.finish(brief, resolution: .failed, publishAt: nil) ? .unresolved : nil
        }
        let desk = try makeDesk(brief.attempt)
        try Task.checkCancellation()
        guard try await docket.reserve(brief) else { return nil }
        let resolution: ReviewResolution
        do {
            switch try await desk.examine(brief) {
            case .issue(let finding):
                resolution = .issued(try brief.resolve(finding))
            case .noGrounds(let reason):
                if let reason, !OrderText.isValid(reason, limit: ReviewRecommendation.dismissalLimit) {
                    throw ReviewRejection.invalidDismissal
                }
                resolution = .noGrounds(reason: reason)
            }
        } catch {
            try Task.checkCancellation()
            if error is CancellationError { throw error }
            if brief.attempt < Self.maximumAttempts, canSwitchModel(after: error) {
                if let rejection = error as? ReviewRejection {
                    guard try await docket.recordRejection(rejection, for: brief) else { return nil }
                }
                return .deferred
            }
            return try await docket.finish(brief, resolution: .failed, publishAt: nil) ? .unresolved : nil
        }
        let release = clock.release(after: now?())
        guard try await docket.finish(brief, resolution: resolution, publishAt: release) else { return nil }
        if release != nil { return .sealed }
        if case .issued = resolution { return .published }
        return .noGrounds
    }
}
