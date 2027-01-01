import Foundation

enum ParliamentaryTurn: Int, CaseIterable, Sendable {
    case motion, opposition, reply, rebuttal, adjournment

    private static let maximumSeconds = 45

    // Leave a short grace period for the local commit after the maximum provider timeout.
    static let filingGrace: TimeInterval = Double(maximumSeconds + 5)

    enum Window {
        case available(Duration)
        case closed(GalleryClosure)
    }

    // Share the time left after both briefs arrive. Leave a minute for the broadcast.
    func window(at time: TimeInterval, in period: BudgetPeriod, budget: ResearchBudget) -> Window {
        let remaining = Self.allCases.count - rawValue
        let protectedCalls = (ResearchBudget.dailyModelCalls + Sitting.perDay - 1) / Sitting.perDay
        let available = SittingClock(period.sitting.id).publication - time - 60
        let seconds = available / Double(remaining)
        guard seconds >= 15 else { return .closed(.time) }
        guard budget.availableCalls(in: period) >= protectedCalls + remaining else { return .closed(.funds) }
        return .available(.seconds(min(Double(Self.maximumSeconds), seconds.rounded(.down))))
    }

    var office: String {
        switch self {
        case .motion, .reply: "The Motion"
        case .opposition, .rebuttal: "The Opposition"
        case .adjournment: "The Speaker"
        }
    }
}

/// Frozen with the draw. Each advocate receives only their own argument.
struct DebateMatter: Codable, Equatable, Sendable {
    let day: Int
    let question: String
    let positions: Debate
    let acceptedVotes: Int
    let winningVotes: Int
    let selectionReason: String
    let fictionalExhibit: String?
    let excerpts: [String]
    let precedent: Precedent?

    struct Precedent: Codable, Equatable, Sendable {
        let reference: String
        let question: String
        let decision: String
    }

    static func precedent(for question: String, among recent: [PublishedDecree]) -> DebateMatter.Precedent? {
        func keywords(_ text: String) -> Set<Substring> {
            Set(Topic.key(text).split(separator: " ").filter {
                $0.count >= 4 && !["should", "would", "could", "does", "must", "when", "what", "have",
                                   "that", "with", "before", "after", "constitute", "considered"].contains($0)
            })
        }
        let terms = keywords(question)
        for publication in recent {
            guard let decree = publication.content, decree.outcome == .ruling,
                  terms.intersection(keywords(publication.title)).count >= 2 else { continue }
            return .init(reference: publication.reference, question: publication.title, decision: decree.decision)
        }
        return nil
    }
}

struct ParliamentaryDebate: Sendable {
    static let target = 240
    static let margin = 240
    static let limit = target + margin
    let cast: ParliamentaryCast
    let lines: [String]

    init(cast: ParliamentaryCast, lines: [String]) throws {
        guard cast.isValid, lines.count == ParliamentaryTurn.allCases.count else { throw DebateError.invalidTranscript }
        for index in lines.indices {
            try Self.validate(lines[index], after: lines.prefix(index))
        }
        self.cast = cast
        self.lines = lines
    }

    static func validate(_ line: String, after previous: ArraySlice<String>) throws {
        guard OrderText.isValid(line, limit: limit), !line.contains(where: \.isNewline),
              line == line.trimmingCharacters(in: .whitespacesAndNewlines),
              !previous.contains(where: { $0.caseInsensitiveCompare(line) == .orderedSame })
        else { throw DebateError.invalidTranscript }
    }
}

enum DebateError: Error { case invalidTranscript, expired }

extension SittingClock {
    // Allow visitors to take their seats before the five-minute examination.
    var galleryOpening: TimeInterval { examination - 15 }
}

enum GalleryClosure: Sendable, Equatable {
    case funds, time, interrupted
}

/// The doors open on schedule even if the House has yet to convene.
enum GalleryAccess: Equatable, Sendable {
    case closed(GalleryClosure)
    case scheduled(opensAt: TimeInterval)
    case open
    case live
    case adjourned
}

struct BroadcastClock: Sendable {
    let started: TimeInterval
    let releases: [TimeInterval]
    let adjournedAt: TimeInterval

    // The Speaker's intervention is public at its release, before formal adjournment.
    func canReplay(at time: TimeInterval) -> Bool {
        guard let finalRelease = releases.last else { return false }
        return finalRelease <= time
    }

    init(day: Int, lines: [String], filedAt: TimeInterval) {
        let sitting = SittingClock(day)
        // An early filing must not consume any of the broadcast behind closed doors.
        let started = max(filedAt, sitting.examination)
        self.started = started

        // Allow roughly three words per second and a pause for each change of speaker.
        // The administrative deadline can shorten the exchange, never stretch it.
        let durations = lines.map { line in
            max(6, (Double(line.split(whereSeparator: \.isWhitespace).count) / 3).rounded() + 1)
        }
        let total = durations.reduce(0, +)
        let duration = min(total, 90, max(0, sitting.publication - started))
        var elapsed: TimeInterval = 0
        releases = durations.map { seconds in
            defer { elapsed += seconds }
            // Rounding a shortened sitting must never release a speech after adjournment.
            return started + min(duration, (elapsed * duration / total).rounded())
        }
        adjournedAt = started + duration
    }
}

struct ParliamentaryBroadcast: Sendable {
    let matter: DebateMatter
    let debate: ParliamentaryDebate
    let clock: BroadcastClock

    init(matter: DebateMatter, debate: ParliamentaryDebate, started: TimeInterval) {
        self.matter = matter
        self.debate = debate
        clock = BroadcastClock(day: matter.day, lines: debate.lines, filedAt: started)
    }
}

enum ParliamentaryGallery: Sendable {
    case waiting(question: String)
    case closed(question: String, reason: GalleryClosure)
    case broadcasting(ParliamentaryBroadcast)
    case unavailable(question: String)
}

protocol ParliamentaryReader: Sendable {
    func publicationID(for day: Int) async throws -> Int?
    func gallery(for day: Int, at time: TimeInterval) async throws -> ParliamentaryGallery?
}

protocol ParliamentaryReplayReader: Sendable {
    func replayableDays(among days: Set<Int>, at time: TimeInterval) async throws -> Set<Int>
}

extension ParliamentaryReplayReader {
    func hasReplay(for day: Int, at time: TimeInterval) async throws -> Bool {
        try await replayableDays(among: [day], at: time).contains(day)
    }
}
