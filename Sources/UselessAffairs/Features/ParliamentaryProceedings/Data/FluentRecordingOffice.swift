import Fluent
import Foundation

final class RecordingRecord: Model, @unchecked Sendable {
    static let schema = "parliamentary_recordings"
    @ID(custom: "day", generatedBy: .user) var id: Int?
    @Field(key: "token") var token: UUID
    @Field(key: "attempt") var attempt: Int
    @Field(key: "claimed_at") var claimedAt: Double
    @OptionalField(key: "receipt") var receipt: VoiceReceipt?
    @OptionalField(key: "public_url") var publicURL: String?
    init() {}
}

struct CreateParliamentaryRecordings: AsyncMigration {
    func prepare(on database: any Database) async throws {
        try await database.schema(RecordingRecord.schema)
            .field("day", .int, .identifier(auto: false))
            .field("token", .uuid, .required)
            .field("attempt", .int, .required)
            .field("claimed_at", .double, .required)
            .field("receipt", .json)
            .field("public_url", .string).create()
    }

    func revert(on database: any Database) async throws {
        try await database.schema(RecordingRecord.schema).delete()
    }
}

struct FluentRecordingOffice: RecordingOffice, RecordingReader {
    let database: any Database
    var narrationBucket: String?

    func claim(day: Int, at time: TimeInterval) async throws -> VoiceJob? {
        guard Sitting.isSession(day), day <= Sitting(at: time).id else { return nil }
        return try await sqliteTransaction(on: database) { db in
            let row: RecordingRecord
            if let existing = try await RecordingRecord.find(day, on: db) {
                // The watchdog stops work well before a stale claim may be replaced.
                guard existing.receipt == nil, existing.attempt < RecordParliament.attemptLimit,
                      time - existing.claimedAt >= VoiceJob.lease
                else { return nil }
                row = existing
                row.attempt += 1
            } else {
                row = RecordingRecord()
                row.id = day
                row.attempt = 1
            }
            guard let broadcast = try await FluentParliament(database: db).broadcast(for: day),
                  broadcast.clock.started <= time, let release = broadcast.clock.releases.last else { return nil }
            row.claimedAt = time
            row.token = UUID()
            try await row.save(on: db)
            return VoiceJob(claimedAt: time, day: day, token: row.token, release: release,
                            debate: broadcast.debate)
        }
    }

    func deliver(_ receipt: VoiceReceipt, url: String, for job: VoiceJob, at time: TimeInterval) async throws {
        try job.validateDelivery(at: time)
        guard receipt.isValid, TigrisArchive.origin(of: url, day: job.day) != nil else {
            throw RecordingError.invalidReceipt
        }
        try await sqliteTransaction(on: database) { db in
            guard let row = try await RecordingRecord.find(job.day, on: db),
                  row.token == job.token, row.receipt == nil else { throw RecordingError.staleClaim }
            row.receipt = receipt
            row.publicURL = url
            try await row.update(on: db)
            let charge = CivicEvent.narration(cpuSeconds: (receipt.cpuMilliseconds + 999) / 1_000)
            try await FluentTreasury(database: db).post(
                charge, for: Investigation.id(forConsultation: job.day), at: Date(timeIntervalSince1970: time)
            )
        }
    }

    // The view requests this small projection only after the replay gate opens.
    func recording(day: Int, at time: TimeInterval) async throws -> RecordingStatus? {
        let row = try await RecordingRecord.query(on: database)
            .field(\.$receipt).field(\.$publicURL).field(\.$attempt).field(\.$claimedAt)
            .filter(\.$id == day).first()
        if let receipt = row?.receipt {
            guard receipt.isValid, let url = row?.publicURL,
                  let origin = TigrisArchive.origin(of: url, day: day) else { return nil }
            return .ready(RecordedVoices(url: url, origin: origin, frames: receipt.frames))
        }
        guard let narrationBucket, let origin = TigrisArchive.origin(bucket: narrationBucket),
              RecordParliament.canStillDeliver(day: day, at: time, attempts: row?.attempt ?? 0,
                                              claimedAt: row?.claimedAt) else { return nil }
        return .pending(origin: origin)
    }
}
