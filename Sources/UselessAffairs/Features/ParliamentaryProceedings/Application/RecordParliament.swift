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

/// Only a spare five-minute wake can be spent on a past sitting.
struct RecordingSchedule: Sendable {
    static let wakeInterval: TimeInterval = 300
    static let claimWindow: TimeInterval = 90
    static let attemptLimit = 2
    static let repairLimit = 2

    let time: TimeInterval
    var wake: Int { Int(time / Self.wakeInterval) }
    var current: Int { Sitting(at: time).id }
    var priority: [Int] { [current, current - 1] }
    var archiveBefore: Int { current - 1 }

    init?(at time: TimeInterval) {
        // Leave room for the watchdog, upload and transaction before the next wake.
        guard time.truncatingRemainder(dividingBy: Self.wakeInterval) <= Self.claimWindow else { return nil }
        self.time = time
    }

    static func finalWindow(for day: Int) -> ClosedRange<TimeInterval> {
        let start = Sitting.start(of: day) + 2 * Sitting.seconds - wakeInterval
        return start...(start + claimWindow)
    }

    // An active routine recording can finish after the last window closes.
    // Archive work never delays admission, even while its lease is active.
    static func canStillDeliver(
        day: Int, at time: TimeInterval, attempts: Int, claimedAt: TimeInterval?, finalWakeTaken: Bool = false
    ) -> Bool {
        let deadline = finalWindow(for: day).upperBound
        if let claimedAt, claimedAt <= deadline, time < claimedAt + VoiceJob.lease { return true }
        return !finalWakeTaken && attempts < attemptLimit && time <= deadline
    }
}

struct VoiceJob: Sendable {
    // A suspended worker can outlive the process watchdog. Its claim must
    // expire before a later wake can take responsibility for the same sitting.
    static let lease: TimeInterval = 240
    let wake: Int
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
    func claim(_ schedule: RecordingSchedule) async throws -> VoiceJob?
    func failed(_ job: VoiceJob, stage: RecordingStage, error: any Error) async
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
    case awaitingRepair
    case ready(RecordedVoices)
}

protocol RecordingReader: Sendable {
    func recording(day: Int, at time: TimeInterval) async throws -> RecordingStatus?
}

enum RecordingStage: String { case synthesis, release, upload, delivery }

enum RecordingError: String, Error {
    case unavailable, invalidReceipt, staleClaim, notReleased
    case memoryPressure, swapPressure, siteUnresponsive, timedOut, engineBusy, synthesisFailed
}

struct RecordParliament: Sendable {
    let office: any RecordingOffice
    let renderer: any SpeechRenderer
    let archive: any VoiceArchive
    var now: @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 }
    var wait: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }

    func run() async throws -> Bool {
        guard let schedule = RecordingSchedule(at: now()),
              let job = try await office.claim(schedule) else { return false }
        var stage = RecordingStage.synthesis
        do {
            try Task.checkCancellation()
            let track = try await renderer.render(job)
            guard track.receipt.isValid, track.receipt.bytes == track.audio.count else {
                throw RecordingError.invalidReceipt
            }
            // The object is public as soon as it reaches storage, even if no
            // gallery link exists yet. Never upload an unreleased speech.
            stage = .release
            let delay = job.release - now()
            if delay > 0 { try await wait(.seconds(delay)) }
            try Task.checkCancellation()
            try job.validateDelivery(at: now())
            stage = .upload
            let url = try await archive.publish(track.audio, day: job.day)
            stage = .delivery
            try await office.deliver(track.receipt, url: url, for: job, at: now())
            return true
        } catch {
            await office.failed(job, stage: stage, error: error)
            throw error
        }
    }
}
