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

    func claim(_ schedule: RecordingSchedule) async throws -> VoiceJob? {
        try await sqliteTransaction(on: database) { db in
            // Check and reserve in the same transaction. A second launcher must
            // not move on to an archive while the first is recording a live case.
            if let last = try await RecordingAttemptRecord.query(on: db).sort(\.$id, .descending).first() {
                guard try last.requireID() < schedule.wake else { return nil }
                if last.outcome == nil {
                    guard schedule.time - last.claimedAt >= VoiceJob.lease else { return nil }
                    last.outcome = "interrupted"
                    try await last.update(on: db)
                }
            }
            for day in schedule.priority {
                if let job = try await reserve(day, schedule: schedule, on: db) { return job }
            }
            guard let candidate = try await repairCandidate(schedule, on: db) else { return nil }
            return try await reserve(candidate, schedule: schedule, on: db)
        }
    }

    private func repairCandidate(_ schedule: RecordingSchedule, on db: any Database) async throws -> Int? {
        // Only select a day. Older failures go first, so one repeatedly failing
        // recording moves behind the other outstanding sittings after its turn.
        let candidate = try await FluentParliament(database: db).completed()
            .field(\.$id)
            .join(RecordingRecord.self, on: \ParliamentaryRecord.$id == \RecordingRecord.$id, method: .left)
            .join(RecordingAttemptRecord.self, on:
                \ParliamentaryRecord.$id == \RecordingAttemptRecord.$day &&
                \RecordingAttemptRecord.$repair == true &&
                \RecordingAttemptRecord.$number == RecordingSchedule.repairLimit, method: .left)
            .filter(\.$id >= Sitting.firstEdition(on: 0)).filter(\.$id < schedule.archiveBefore)
            .filter(\.$started <= schedule.time)
            .filter(RecordingRecord.self, \.$receipt == nil)
            .filter(.path(["wake"], schema: RecordingAttemptRecord.schema), .equal, .null)
            .group(.or) {
                $0.filter(.path(["day"], schema: RecordingRecord.schema), .equal, .null)
                    .filter(RecordingRecord.self, \.$claimedAt <= schedule.time - VoiceJob.lease)
            }
            .sort(RecordingRecord.self, \.$claimedAt).sort(\.$id).first()
        return try candidate?.requireID()
    }

    private func reserve(_ day: Int, schedule: RecordingSchedule, on db: any Database) async throws -> VoiceJob? {
        guard Sitting.isSession(day) else { return nil }
        let repair = day < schedule.archiveBefore
        let row = try await RecordingRecord.find(day, on: db) ?? RecordingRecord()
        if row.id != nil {
            guard row.receipt == nil, schedule.time - row.claimedAt >= VoiceJob.lease,
                  repair || row.attempt < RecordingSchedule.attemptLimit else { return nil }
        } else {
            row.id = day
            row.attempt = 0
        }
        let attempt = RecordingAttemptRecord()
        attempt.id = schedule.wake
        attempt.day = day
        attempt.repair = repair
        attempt.number = repair ? try await Self.repairs(for: day, on: db) + 1 : row.attempt + 1
        attempt.claimedAt = schedule.time
        // A damaged transcript must not block all later repairs. Count its
        // failed reservation without passing malformed lines to Kokoro.
        let broadcast: ParliamentaryBroadcast?
        do {
            guard let available = try await FluentParliament(database: db).broadcast(for: day),
                  available.clock.started <= schedule.time else { return nil }
            broadcast = available
        } catch DebateError.invalidTranscript, is DecodingError, FluentError.invalidField {
            guard repair else { return nil }
            broadcast = nil
            attempt.outcome = "selection.invalidTranscript"
        }
        try await attempt.create(on: db)
        row.attempt += 1
        row.claimedAt = schedule.time
        row.token = UUID()
        try await row.save(on: db)
        guard let broadcast, let release = broadcast.clock.releases.last else { return nil }
        return VoiceJob(wake: schedule.wake, claimedAt: schedule.time, day: day, token: row.token,
                        release: release, debate: broadcast.debate)
    }

    private static func repairs(for day: Int, on db: any Database) async throws -> Int {
        try await RecordingAttemptRecord.query(on: db).filter(\.$day == day).filter(\.$repair == true).count()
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
            try await Self.finish(job, outcome: "delivered", on: db)
            let charge = CivicEvent.narration(cpuSeconds: (receipt.cpuMilliseconds + 999) / 1_000)
            try await FluentTreasury(database: db).post(
                charge, for: Investigation.id(forConsultation: job.day), at: Date(timeIntervalSince1970: time)
            )
        }
    }

    func recording(day: Int, at time: TimeInterval) async throws -> RecordingStatus? {
        // A delivery between the receipt and journal reads could otherwise end
        // polling just as the MP3 becomes available.
        try await sqliteTransaction(on: database) { db in
            try await recording(day: day, at: time, on: db)
        }
    }

    private func recording(day: Int, at time: TimeInterval, on db: any Database) async throws -> RecordingStatus? {
        let row = try await RecordingRecord.query(on: db)
            .field(\.$receipt).field(\.$publicURL).field(\.$attempt).field(\.$claimedAt)
            .filter(\.$id == day).first()
        if let receipt = row?.receipt {
            guard receipt.isValid, let url = row?.publicURL,
                  let origin = TigrisArchive.origin(of: url, day: day) else { return nil }
            return .ready(RecordedVoices(url: url, origin: origin, frames: receipt.frames))
        }
        guard let narrationBucket, let origin = TigrisArchive.origin(bucket: narrationBucket) else { return nil }
        let last = row == nil ? nil : try await RecordingAttemptRecord.query(on: db)
            .filter(\.$day == day).sort(\.$id, .descending).first()
        // A reported failure is final for this attempt, even before the lease expires.
        let activeClaim = last?.outcome == nil ? row?.claimedAt : nil
        // Another sitting may already have taken the last chance to start.
        var finalWakeTaken = false
        if RecordingSchedule.finalWindow(for: day).contains(time), let schedule = RecordingSchedule(at: time) {
            finalWakeTaken = try await RecordingAttemptRecord.find(schedule.wake, on: db) != nil
        }
        if RecordingSchedule.canStillDeliver(day: day, at: time, attempts: row?.attempt ?? 0,
                                             claimedAt: activeClaim, finalWakeTaken: finalWakeTaken) {
            return .pending(origin: origin)
        }
        if let last, last.repair, last.number >= RecordingSchedule.repairLimit,
           last.outcome != nil || time >= last.claimedAt + VoiceJob.lease { return nil }
        return .awaitingRepair
    }
}
