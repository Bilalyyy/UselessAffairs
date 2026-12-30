import Foundation

/// A projection of confirmed business. An unallocated slot is never a promised hearing.
struct SittingBoard: Sendable {
    struct Entry: Sendable {
        enum State: Sendable {
            case provisional, scheduled, voting, referred, examining, retry, sealed, issued
        }
        let date: TimeInterval
        let procedure: Procedure
        let question: String
        let state: State
        var consultation: Int?
        var publication: Int?
        var revision: Int?
    }

    let time: TimeInterval
    let deliberationsSuspendedUntil: Sitting?
    let entries: [Entry]
    let decisions: [Entry]

    var current: Sitting { Sitting(at: time) }
    var inSession: [Entry] {
        entries.filter { $0.date <= time && $0.state != .voting }.sorted { $0.date < $1.date }
    }
    var upcoming: [Entry] {
        entries.filter { $0.date > time }.sorted { $0.date < $1.date }
    }
}

protocol SittingReader: Sendable {
    func board(at time: TimeInterval) async throws -> SittingBoard
}
