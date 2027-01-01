import Fluent
import Foundation
import Logging

/// A single reservation per five-minute wake, including across overlapping launches.
/// The repair count is independent of attempts made before this journal existed.
final class RecordingAttemptRecord: Model, @unchecked Sendable {
    static let schema = "parliamentary_recording_attempts"
    @ID(custom: "wake", generatedBy: .user) var id: Int?
    @Field(key: "day") var day: Int
    @Field(key: "repair") var repair: Bool
    @Field(key: "number") var number: Int
    @Field(key: "claimed_at") var claimedAt: Double
    @OptionalField(key: "outcome") var outcome: String?
    init() {}
}

struct CreateRecordingAttempts: AsyncMigration {
    func prepare(on database: any Database) async throws {
        try await database.schema(RecordingAttemptRecord.schema)
            .field("wake", .int, .identifier(auto: false))
            .field("day", .int, .required)
            .field("repair", .bool, .required)
            .field("number", .int, .required)
            .field("claimed_at", .double, .required)
            .field("outcome", .string)
            .unique(on: "day", "repair", "number")
            .create()
    }

    func revert(on database: any Database) async throws {
        try await database.schema(RecordingAttemptRecord.schema).delete()
    }
}

extension FluentRecordingOffice {
    func failed(_ job: VoiceJob, stage: RecordingStage, error: any Error) async {
        // Never store provider payloads, helper output or arbitrary error descriptions.
        let outcome = stage.rawValue + "." + Self.cause(error)
        let logger = Logger(label: "ministry.recordings")
        logger.warning("Parliamentary recording failed", metadata: [
            "day": "\(job.day)", "wake": "\(job.wake)", "outcome": "\(outcome)"
        ])
        do {
            try await sqliteTransaction(on: database) { db in
                try await Self.finish(job, outcome: outcome, on: db)
            }
        } catch {
            logger.error("Could not persist recording failure for sitting \(job.day)")
        }
    }

    static func finish(_ job: VoiceJob, outcome: String, on db: any Database) async throws {
        try await RecordingAttemptRecord.query(on: db)
            .filter(\.$id == job.wake).filter(\.$day == job.day).filter(\.$outcome == nil)
            .set(\.$outcome, to: outcome).update()
    }

    private static func cause(_ error: any Error) -> String {
        switch error {
        case let recording as RecordingError: return recording.rawValue
        case ConnectorError.gatewayStatus(let status) where (100...599).contains(status): return "http_\(status)"
        case is ConnectorError: return "connector"
        case is CancellationError: return "cancelled"
        case is DecodingError: return "decoding"
        case is any DatabaseError: return "database"
        default: return "unknown"
        }
    }
}
