import Foundation

enum ConsultationError: Error, Equatable {
    case configuration, unavailable, overlapping, closed, invalidSlate
}

struct ConsultationPolicy: Sendable {
    let enabled: Bool
    let duration: Int
    let firstDuration: Int
    let schedule: BallotSchedule

    init(
        enabled: String? = nil, duration: String? = nil, firstDuration: String? = nil,
        schedule: BallotSchedule = .duration
    ) throws {
        guard let active = Bool(enabled ?? "true"),
              let seconds = Int(duration ?? "86400"), (1...604800).contains(seconds),
              let first = Int(firstDuration ?? String(seconds)), (1...604800).contains(first) else {
            throw ConsultationError.configuration
        }
        self.enabled = active
        self.duration = seconds
        self.firstDuration = first
        self.schedule = active ? schedule : .duration
    }

    func deadline(at time: TimeInterval, first: Bool) throws -> TimeInterval {
        guard enabled else { return time }
        switch schedule {
        case .paris: return try schedule.window(at: time).end
        case .sessions:
            let end = try schedule.window(at: time).end
            guard end - time >= Sitting.minimumVotingTime else { throw EditorialError.staleEdition }
            return end
        case .duration: return time + Double(first ? firstDuration : duration)
        }
    }
}

struct BallotOption: Codable, Equatable, Sendable {
    let id: Int
    let question: String
    var fictionalExhibit: String? = nil
    var admission: AdmissionRoute? = nil
    var foundingReference: Int? = nil
}

enum VoteOutcome: Sendable { case accepted, duplicate, invalid }

struct Consultation: Codable, Sendable {
    let day: Int
    let opens: TimeInterval
    let closes: TimeInterval
    // Preserve the pre-vote editorial ranking for ties and abstention.
    let options: [BallotOption]
    var counts: [Int: Int] = [:]
    var flagged: [Int: Int] = [:]
    var duplicates = 0
    var invalid = 0
    private var window: Int?
    private var recent: [Int: Int] = [:]

    init(day: Int, options: [BallotOption], now: TimeInterval, duration: Int) throws {
        try self.init(day: day, options: options, now: now, closingAt: now + Double(duration))
    }

    init(day: Int, options: [BallotOption], now: TimeInterval, closingAt deadline: TimeInterval) throws {
        guard (0...604800).contains(deadline - now), (1...TopicEdition.ballotSize).contains(options.count),
              deadline == now || options.count == TopicEdition.ballotSize,
              Set(options.map(\.id)).count == options.count,
              Set(options.map { Topic.key($0.question) }).count == options.count,
              options.allSatisfy({ $0.id >= 0 }) else { throw ConsultationError.invalidSlate }
        self.day = day
        self.options = options
        opens = now
        closes = deadline
    }

    func isOpen(at time: TimeInterval) -> Bool { opens <= time && time < closes }

    mutating func cast(_ id: Int, duplicate: Bool, at time: TimeInterval) throws -> VoteOutcome {
        guard isOpen(at: time) else { throw ConsultationError.closed }
        guard options.contains(where: { $0.id == id }) else {
            invalid += 1
            return .invalid
        }
        guard !duplicate else {
            duplicates += 1
            return .duplicate
        }
        counts[id, default: 0] += 1
        // Fixed ten-second windows relative to opening. At six ballots the
        // entire window becomes noteworthy. It never changes the official count.
        let bucket = Int((time - opens) / 10)
        if bucket != window {
            window = bucket
            recent = [:]
        }
        recent[id, default: 0] += 1
        let volume = recent.values.reduce(0, +)
        if volume == 6 {
            for (candidate, votes) in recent { flagged[candidate, default: 0] += votes }
        } else if volume > 6 {
            flagged[id, default: 0] += 1
        }
        return .accepted
    }

    func report(at time: TimeInterval) -> IntegrityReport? {
        guard time >= closes else { return nil }
        return IntegrityReport(self)
    }
}

struct IntegrityReport: Sendable {
    let winner: BallotOption
    let reason: String
    let accepted: Int
    let margin: Int
    let unusual: Int
    let sensitive: Bool

    fileprivate init(_ poll: Consultation) {
        // max(by:) retains the first maximum, so the same editorial tie-break
        // applies to the actual count and the sensitivity calculation.
        func leading(_ totals: [Int: Int]) -> BallotOption {
            poll.options.max { totals[$0.id, default: 0] < totals[$1.id, default: 0] } ?? poll.options[0]
        }
        winner = leading(poll.counts)
        accepted = poll.counts.values.reduce(0, +)
        let ordered = poll.options.map { poll.counts[$0.id, default: 0] }.sorted(by: >)
        margin = ordered.count > 1 ? ordered[0] - ordered[1] : 0
        if poll.opens == poll.closes { reason = "Direct ministerial selection" }
        else if accepted == 0 { reason = "Ministerial recommendation retained in the absence of votes" }
        else if margin == 0 { reason = "Tie resolved by the prior ministerial ranking" }
        else { reason = "Highest number of valid ballots" }
        unusual = poll.flagged.values.reduce(0, +)
        var adjusted = poll.counts
        for (id, value) in poll.flagged { adjusted[id, default: 0] -= value }
        sensitive = leading(adjusted).id != winner.id
    }
}

struct ConsultationSnapshot: Sendable {
    let poll: Consultation
    let key: Data
}

/// Open ballots expose neither interim totals nor the Ministry's prior ranking.
struct ConsultationListing: Sendable {
    enum Result: Sendable {
        case open(count: Int)
        case closed(winner: String, votes: Int)
        case direct(winner: String)
    }

    let day: Int
    let closes: TimeInterval
    let result: Result

    init(_ poll: Consultation, at time: TimeInterval) {
        day = poll.day
        closes = poll.closes
        if let report = poll.report(at: time) {
            result = poll.opens == poll.closes
                ? .direct(winner: report.winner.question)
                : .closed(winner: report.winner.question, votes: report.accepted)
        } else {
            result = .open(count: poll.options.count)
        }
    }
}

/// Scheduling and communications need the latest poll without its signing key.
protocol LatestBallotReader: Sendable {
    func latestPoll() async throws -> Consultation?
}

protocol ConsultationReader: Sendable {
    func read(day: Int?) async throws -> ConsultationSnapshot?
    func participated(_ marker: String) async throws -> Bool
    func archive(excluding day: Int, at time: TimeInterval) async throws -> [ConsultationListing]
}

protocol BallotWriter: Sendable {
    func vote(day: Int, candidate: Int, marker: String) async throws -> VoteOutcome
}
