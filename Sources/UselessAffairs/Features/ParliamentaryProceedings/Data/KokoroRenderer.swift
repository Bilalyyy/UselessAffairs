import Foundation
import NIOPosix

/// The helper supervises a disposable process. No model, credentials or Python
/// runtime are loaded into the HTTP service. Only the five speeches cross over.
struct KokoroRenderer: SpeechRenderer {
    let root: URL
    let pool: NIOThreadPool

    // Only accept classifications from the supervisor in Scripts/voices/record.py.
    static func failure(for status: Int32) -> RecordingError {
        switch status {
        case 20: .memoryPressure
        case 21: .swapPressure
        case 22: .siteUnresponsive
        case 23: .timedOut
        case 24: .engineBusy
        case 25: .synthesisFailed
        default: .unavailable
        }
    }

    func render(_ job: VoiceJob) async throws -> RenderedSpeech {
        try await pool.runIfActive {
            let directory = root.appendingPathComponent("runtime/recordings")
            let track = directory.appendingPathComponent(job.token.uuidString + ".mp3")
            defer { try? FileManager.default.removeItem(at: track) }
            let process = Process()
            let engine = root.appendingPathComponent("runtime/kokoro")
            process.executableURL = engine.appendingPathComponent("venv/bin/python")
            process.currentDirectoryURL = engine
            process.arguments = ["-I", "-B", root.appendingPathComponent("Scripts/voices/record.py").path,
                                 track.path]
            process.environment = ["PATH": "/usr/bin:/bin", "HOME": engine.path, "LANG": "C.UTF-8",
                                   "OMP_NUM_THREADS": "1", "OPENBLAS_NUM_THREADS": "1",
                                   "MKL_NUM_THREADS": "1", "MALLOC_ARENA_MAX": "1"]
            let input = directory.appendingPathComponent(job.token.uuidString + ".json")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let script = KokoroScript(job.debate)
            try JSONEncoder().encode(script).write(to: input, options: .withoutOverwriting)
            defer { try? FileManager.default.removeItem(at: input) }
            let handle = try FileHandle(forReadingFrom: input)
            defer { try? handle.close() }
            process.standardInput = handle
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            guard process.terminationReason == .exit else { throw RecordingError.unavailable }
            if process.terminationStatus != 0 {
                throw Self.failure(for: process.terminationStatus)
            }
            guard let data = try output.fileHandleForReading.read(upToCount: 1024) else {
                throw RecordingError.unavailable
            }
            let receipt = try JSONDecoder().decode(VoiceReceipt.self, from: data)
            let attrs = try FileManager.default.attributesOfItem(atPath: track.path)
            guard receipt.isValid, attrs[.type] as? FileAttributeType == .typeRegular,
                  attrs[.size] as? Int == receipt.bytes else { throw RecordingError.invalidReceipt }
            return try RenderedSpeech(audio: Data(contentsOf: track), receipt: receipt)
        }
    }
}

struct KokoroScript: Encodable, Sendable {
    struct Speech: Encodable, Sendable {
        let text: String
        let voice: String
        let speed: Double
    }
    let speeches: [Speech]

    init(_ debate: ParliamentaryDebate) {
        speeches = ParliamentaryTurn.allCases.map { turn in
            let profile = debate.cast.member(for: turn).voice
            return Speech(text: debate.lines[turn.rawValue], voice: profile.id, speed: profile.speed)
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
        case .finch: ("am_michael", 1.07)
        case .beckett: ("af_sarah", 0.95)
        }
    }
}
