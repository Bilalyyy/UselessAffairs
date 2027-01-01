import Foundation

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
    let debate: ParliamentaryDebate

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

enum RecordingStatus: Sendable {
    case pending(origin: String)
    case ready(RecordedVoices)
}

protocol RecordingReader: Sendable {
    func recording(day: Int, at time: TimeInterval) async throws -> RecordingStatus?
}

enum RecordingError: Error { case unavailable, invalidReceipt, staleClaim, notReleased }

struct RecordParliament: Sendable {
    let office: any RecordingOffice
    let renderer: any SpeechRenderer
    let archive: any VoiceArchive
    var now: @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 }
    var wait: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }

    static let attemptLimit = 2
    private static let wakeInterval: TimeInterval = 300
    private static let claimWindow: TimeInterval = 90

    // The last chance to start is the final wake of the following sitting.
    // A claim made at the end of that window may still be rendering.
    static func canStillDeliver(day: Int, at time: TimeInterval, attempts: Int, claimedAt: TimeInterval?) -> Bool {
        if let claimedAt, time < claimedAt + VoiceJob.lease { return true }
        let lastWake = Sitting.start(of: day) + 2 * Sitting.seconds - wakeInterval
        return attempts < attemptLimit && time <= lastWake + claimWindow
    }

    func run() async throws -> Bool {
        let time = now()
        // Leave room for the watchdog, upload and transaction before the next wake.
        guard time.truncatingRemainder(dividingBy: Self.wakeInterval) <= Self.claimWindow else { return false }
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
