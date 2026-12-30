import Foundation

/// The afternoon edition is optional. A missed window never creates a backlog.
enum GazetteSchedule: String, Sendable {
    case daily = "1", twiceDaily = "2"

    init(setting: String?) throws {
        guard let schedule = Self(rawValue: setting ?? "1") else { throw CommunicationError.invalidConfiguration }
        self = schedule
    }

    func window(at time: TimeInterval) -> GazetteWindow? {
        let day = Int(time / 86_400) * 86_400
        let hour = (Int(time) - day) / 3600
        guard hour >= 8, hour < 16 || self == .twiceDaily else { return nil }
        return GazetteWindow(start: day + (hour < 16 ? 8 : 16) * 3600)
    }
}

struct GazetteWindow: Sendable, Equatable {
    let start: Int
    var end: TimeInterval { Double(start + 8 * 3600) }

    func contains(_ time: TimeInterval) -> Bool { time >= Double(start) && time < end }
}

/// Only a public question and its ruling go to the editor.
struct GazetteCandidate: Sendable, Equatable {
    static let limit = 12
    static let lifetime: TimeInterval = 86_400
    let publicationID: Int
    let question: String
    let decision: String

    init?(_ entry: PublishedDecree, at time: TimeInterval) {
        guard let decree = entry.content, decree.outcome == .ruling,
              decree.issuedAt.timeIntervalSince1970 <= time,
              decree.issuedAt.timeIntervalSince1970 > time - Self.lifetime else { return nil }
        publicationID = entry.publicationID
        question = entry.title
        decision = decree.decision
    }
}

protocol GazetteEditor: Sendable {
    func choose(from candidates: [GazetteCandidate]) async throws -> Int?
}

protocol GazetteStore: Sendable {
    /// Reserve the edition and one model call together. Empty means no work is due.
    func reserve(_ window: GazetteWindow, channel: String) async throws -> [GazetteCandidate]
    func finish(_ window: GazetteWindow, choice: GazetteCandidate?, target: NoticeTarget) async throws -> Bool
}

struct SelectGazette: Sendable {
    let schedule: GazetteSchedule
    let store: any GazetteStore
    let makeEditor: @Sendable () throws -> any GazetteEditor

    func callAsFunction(at time: TimeInterval, target: NoticeTarget) async throws -> Bool {
        guard let window = schedule.window(at: time) else { return false }
        let editor = try makeEditor()
        let candidates = try await store.reserve(window, channel: target.channel)
        guard !candidates.isEmpty else { return false }
        try Task.checkCancellation()
        let id = try await editor.choose(from: candidates)
        let choice = candidates.first { $0.publicationID == id }
        guard id == nil || choice != nil else { throw CommunicationError.invalidReservation }
        return try await store.finish(window, choice: choice, target: target)
    }
}
