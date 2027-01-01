import Foundation

struct VoiceScript: Encodable, Sendable {
    struct Speech: Encodable, Sendable {
        let text: String
        let voice: String
        let speed: Double
    }
    let speeches: [Speech]

    init(_ debate: ParliamentaryDebate) {
        let cast = debate.cast
        let members = [cast.motion, cast.opposition, cast.speaker]
        var assigned: [Parliamentarian: String] = [:]
        // Reserve each member's preferred voice before choosing substitutes.
        var reserved = Set(members.map { $0.voice.id })
        for member in members {
            let preferred = member.voice.id
            if assigned.values.contains(preferred) {
                let choices = Parliamentarian.allCases.map { $0.voice.id }
                if let spare = choices.first(where: { $0.prefix(2) == preferred.prefix(2) && !reserved.contains($0) }) {
                    assigned[member] = spare
                    reserved.insert(spare)
                }
            } else {
                assigned[member] = preferred
            }
        }
        speeches = ParliamentaryTurn.allCases.map { turn in
            let member = debate.cast.member(for: turn)
            return Speech(text: debate.lines[turn.rawValue], voice: assigned[member] ?? member.voice.id,
                          speed: member.voice.speed)
        }
    }
}

private extension Parliamentarian {
    var voice: (id: String, speed: Double) {
        switch self {
        case .whitmore: ("bm_daniel", 0.94)
        case .pritchard: ("bf_emma", 1.00)
        case .pennington: ("bm_george", 0.98)
        case .holloway: ("bf_alice", 1.04)
        case .blackwell: ("bm_lewis", 1.00)
        case .ashford: ("bf_isabella", 0.98)
        case .fairchild: ("bm_fable", 1.03)
        case .langley: ("bf_lily", 1.02)
        case .finch: ("bm_daniel", 1.07)
        case .beckett: ("bf_alice", 0.95)
        }
    }
}

struct VoiceReceipt: Codable, Sendable {
    // Per-turn PCM frame counts include the pause before the next turn.
    let frames: [Int]
    let cpuMilliseconds: Int
    let bytes: Int

    var isValid: Bool {
        frames.count == ParliamentaryTurn.allCases.count &&
        frames.allSatisfy { (1...1_440_000).contains($0) } &&
        frames.reduce(0, +) <= 24_000 * 210 &&
        (1...180_000).contains(cpuMilliseconds) && (1...4_000_000).contains(bytes)
    }
}

struct VoiceJob: Sendable {
    // A suspended worker can outlive the process watchdog. Its claim must
    // expire before a later wake can take responsibility for the same sitting.
    static let lease: TimeInterval = 240
    let claimedAt: TimeInterval
    let day: Int
    let token: UUID
    let release: TimeInterval
    let script: VoiceScript

    func validateDelivery(at time: TimeInterval) throws {
        guard time >= release else { throw RecordingError.notReleased }
        guard time < claimedAt + Self.lease else { throw RecordingError.staleClaim }
    }
}

struct RenderedSpeech: Sendable {
    let audio: Data
    let receipt: VoiceReceipt
}

struct RecordedVoices: Sendable {
    let url: String
    let origin: String
    let frames: [Int]
}

protocol RecordingOffice: Sendable {
    func claim(day: Int, at time: TimeInterval) async throws -> VoiceJob?
    func deliver(_ receipt: VoiceReceipt, url: String, for job: VoiceJob, at time: TimeInterval) async throws
}

protocol SpeechRenderer: Sendable {
    func render(_ job: VoiceJob) async throws -> RenderedSpeech
}

protocol VoiceArchive: Sendable {
    func publish(_ audio: Data, day: Int) async throws -> String
}

protocol RecordingReader: Sendable {
    func recording(day: Int) async throws -> RecordedVoices?
}

enum RecordingError: Error { case unavailable, invalidReceipt, staleClaim, notReleased }

struct RecordParliament: Sendable {
    let office: any RecordingOffice
    let renderer: any SpeechRenderer
    let archive: any VoiceArchive
    var now: @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 }
    var wait: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }

    func run() async throws -> Bool {
        let time = now()
        // Leave room for the watchdog, upload and transaction before the next wake.
        guard time.truncatingRemainder(dividingBy: 300) <= 90 else { return false }
        let current = Sitting(at: time).id
        for day in [current, current - 1] {
            guard let job = try await office.claim(day: day, at: time) else { continue }
            try Task.checkCancellation()
            let track = try await renderer.render(job)
            guard track.receipt.isValid, track.receipt.bytes == track.audio.count else {
                throw RecordingError.invalidReceipt
            }
            // The object is public as soon as it reaches storage, even if no
            // gallery link exists yet. Never upload an unreleased speech.
            let delay = job.release - now()
            if delay > 0 { try await wait(.seconds(delay)) }
            try Task.checkCancellation()
            try job.validateDelivery(at: now())
            let url = try await archive.publish(track.audio, day: day)
            try await office.deliver(track.receipt, url: url, for: job, at: now())
            return true
        }
        return false
    }
}
