import Foundation

/// A sitting starts on a UTC quarter hour. Its ordinary poll closes at that instant.
/// Keep historical day numbers intact and put the new keys in a disjoint range.
struct Sitting: Equatable, Sendable {
    static let seconds: TimeInterval = 900
    static let perDay = 96
    static let minimumVotingTime: TimeInterval = 60
    private static let base = 1_000_000

    let id: Int
    init(at time: TimeInterval) {
        id = Self.base + Int(time / Self.seconds)
    }

    private init(id: Int) { self.id = id }

    static func start(of id: Int) -> TimeInterval { Double(id - base) * seconds }
    var start: TimeInterval { Self.start(of: id) }
    var next: Self { Self(id: id + 1) }
    var indexToday: Int { (id - Self.base) % Self.perDay }
    var procedure: Procedure {
        switch indexToday % 4 {
        case 0: .ordinary
        case 1: .appeal
        case 2: .clarification
        default: .exOfficio
        }
    }

    /// Allow for the entire outstanding queue after a missed sitting. Skip
    /// whole hours arithmetically even when bookings extend years ahead.
    func nextAppointment(in queue: Procedure.Queue, pending: Int, after lastBooking: Int?) -> Self {
        let seats = queue == .citizen ? 2 : 1
        var cursor = Self(id: id + (pending / seats) * 4)
        for _ in 0..<(pending % seats) {
            cursor = cursor.nextSeat(in: queue)
        }
        return Self(id: max(cursor.id, lastBooking ?? id)).nextSeat(in: queue)
    }

    private func nextSeat(in queue: Procedure.Queue) -> Self {
        var candidate = next
        while candidate.procedure.queue != queue { candidate = candidate.next }
        return candidate
    }

    static func isOverdue(_ edition: Int, at time: TimeInterval) -> Bool {
        isSession(edition) && edition < Sitting(at: time).id
    }

    static func isSession(_ edition: Int) -> Bool { edition >= base }

    // Reserve retention and cooling periods remain calendar rules across cutover.
    static func day(of edition: Int) -> Int {
        isSession(edition) ? (edition - base) / perDay : edition
    }

    static func firstEdition(on day: Int) -> Int { base + day * perDay }
}

enum Procedure: String, Codable, Sendable {
    case ordinary, appeal, clarification, exOfficio

    enum Queue: String, Codable, Sendable { case citizen, minister }
    var queue: Queue? {
        switch self {
        case .ordinary: nil
        case .appeal, .clarification: .citizen
        case .exOfficio: .minister
        }
    }
}

/// Only a reference to an existing public decree crosses this boundary.
struct Appointment: Sendable, Equatable {
    let ticket: UUID
    let publicationID: Int
    let procedure: Procedure
    let bookedFor: Int
    let calledIn: Int?
}

protocol SessionAgenda: Sendable {
    func book(ticket: UUID, publicationID: Int, procedure: Procedure) async throws -> Appointment
    func releaseOrders() async throws
    /// Durable handoff. A repeated wake reads the same assignment.
    func callNext() async throws -> Appointment?
    func reserved(for sitting: Sitting) async throws -> Bool
    func availableCalls() async throws -> Int
}

/// Derive milestones from the original appointment, never from the last wake.
/// A late worker skips elapsed intervals rather than starting another 15 minutes.
struct SittingClock: Sendable {
    let start: TimeInterval
    init(_ slot: Int) { start = Sitting.start(of: slot) }

    func nextMilestone(after time: TimeInterval) -> TimeInterval? {
        [examination, deliberation, publication].first { $0 > time }
    }

    // Recheck after inference. A response that crossed the boundary can publish now.
    func release(after time: TimeInterval?) -> TimeInterval? {
        guard let time, time < publication else { return nil }
        return publication
    }

    var examination: TimeInterval { start + Sitting.seconds / 3 }
    var deliberation: TimeInterval { start + 2 * Sitting.seconds / 3 }
    var publication: TimeInterval { start + Sitting.seconds }
}
