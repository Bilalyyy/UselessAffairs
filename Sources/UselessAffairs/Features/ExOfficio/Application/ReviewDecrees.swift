import Foundation

/// Only issued orders enter the public register. Keep genuine dismissals
/// distinct from stale work or provider failures in the private docket.
enum ReviewResolution: Codable, Equatable, Sendable {
    case issued(ReviewOrder)
    case noGrounds
    case failed
    case superseded
}

protocol ReviewDocket: Sendable {
    func schedule(for sitting: Sitting) async throws -> Bool
    func next() async throws -> ReviewBrief?
    func reserve(_ brief: ReviewBrief) async throws -> Bool
    func finish(_ brief: ReviewBrief, resolution: ReviewResolution) async throws -> Bool
}

protocol ReviewDesk: Sendable {
    /// Nil is an explicit finding of no grounds, never a parsing failure.
    func examine(_ brief: ReviewBrief) async throws -> ReviewFinding?
}

struct ReviewDecrees: Sendable {
    static let maximumAttempts = 3
    enum Outcome: Sendable { case published, noGrounds, deferred, unresolved }
    let docket: any ReviewDocket
    let makeDesk: @Sendable (Int) throws -> any ReviewDesk

    func callAsFunction() async throws -> Outcome? {
        guard let brief = try await docket.next() else { return nil }
        if brief.attempt > Self.maximumAttempts {
            return try await docket.finish(brief, resolution: .failed) ? .unresolved : nil
        }
        let desk = try makeDesk(brief.attempt)
        try Task.checkCancellation()
        guard try await docket.reserve(brief) else { return nil }
        let order: ReviewOrder?
        do {
            order = try await desk.examine(brief).map(brief.resolve)
        } catch {
            try Task.checkCancellation()
            if error is CancellationError { throw error }
            if brief.attempt < Self.maximumAttempts, canSwitchModel(after: error) { return .deferred }
            return try await docket.finish(brief, resolution: .failed) ? .unresolved : nil
        }
        let resolution = order.map(ReviewResolution.issued) ?? .noGrounds
        guard try await docket.finish(brief, resolution: resolution) else { return nil }
        return order == nil ? .noGrounds : .published
    }
}
