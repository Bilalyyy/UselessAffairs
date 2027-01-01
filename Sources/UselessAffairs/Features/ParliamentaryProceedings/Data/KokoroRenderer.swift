import Foundation
import NIOPosix

/// The helper supervises a disposable process. No model, credentials or Python
/// runtime are loaded into the HTTP service. Only the five speeches cross over.
struct KokoroRenderer: SpeechRenderer {
    let root: URL
    let pool: NIOThreadPool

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
            try JSONEncoder().encode(job.script).write(to: input, options: .withoutOverwriting)
            defer { try? FileManager.default.removeItem(at: input) }
            let handle = try FileHandle(forReadingFrom: input)
            defer { try? handle.close() }
            process.standardInput = handle
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0,
                  let data = try output.fileHandleForReading.read(upToCount: 1024) else {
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
