import Fluent
import Foundation

final class ParliamentaryRecord: Model, @unchecked Sendable {
    static let schema = "parliamentary_broadcasts"
    @ID(custom: "day", generatedBy: .user) var id: Int?
    @Field(key: "matter") var matter: DebateMatter
    @Field(key: "members") var members: ParliamentaryCast
    @Field(key: "reserved") var reserved: Int
    @Field(key: "lines") var lines: [String]
    @OptionalField(key: "started") var started: Double?
    init() {}
}

struct CreateParliamentaryBroadcasts: AsyncMigration {
    func prepare(on database: any Database) async throws {
        try await database.schema(ParliamentaryRecord.schema)
            .field("day", .int, .identifier(auto: false))
            .field("matter", .json, .required)
            .field("members", .json, .required)
            .field("reserved", .int, .required)
            .field("lines", .json, .required)
            .field("started", .double).create()
    }

    func revert(on database: any Database) async throws {
        try await database.schema(ParliamentaryRecord.schema).delete()
    }
}

struct FluentParliament: ParliamentaryClerk, ParliamentaryReader, ParliamentaryReplayReader {
    let database: any Database
    var draw: @Sendable () -> ParliamentaryCast = ParliamentaryCast.draw

    func reserve(day: Int, at time: TimeInterval) async throws -> ParliamentaryCall? {
        let period = BudgetPeriod(Date(timeIntervalSince1970: time))
        guard period.sitting.id == day else { return nil }
        return try await sqliteTransaction(on: database) { db in
            let existing = try await ParliamentaryRecord.find(day, on: db)
            let previous = existing?.lines ?? []
            // A reservation without a reply is an uncertain call. Never buy it twice.
            guard (existing?.reserved ?? 0) == previous.count,
                  let turn = ParliamentaryTurn(rawValue: previous.count),
                  try await Self.hasActiveCase(in: period.sitting, on: db) else { return nil }

            guard let account = try await ResearchBudgetRecord.find(period.month, on: db) else { return nil }
            var budget = account.ledger
            try budget.start(period)
            guard let timeout = turn.timeout(at: time, in: period, budget: budget) else { return nil }

            let row: ParliamentaryRecord
            if let existing {
                row = existing
            } else {
                guard let matter = try await ParliamentaryDossier(database: db).read(day: day, at: time) else { return nil }
                row = ParliamentaryRecord()
                row.id = day
                row.matter = matter
                row.members = draw()
                row.lines = []
            }
            guard row.members.isValid, row.matter.day == day else { throw DebateError.invalidTranscript }
            row.reserved = previous.count + 1
            try await row.save(on: db)
            // Commit one debit together with its position in the transcript.
            try budget.reserveModelCall()
            account.ledger = budget
            try await account.update(on: db)
            let posting = TreasuryPosting(
                investigationID: Investigation.id(forConsultation: day), phase: .parliament,
                resource: .deliberation, slot: budget.modelCallsToday
            )
            try await FluentTreasury(database: db).post(posting, period: period, at: time)
            return ParliamentaryCall(matter: row.matter, cast: row.members, turn: turn, previous: previous, timeout: timeout)
        }
    }

    func file(_ line: String, for call: ParliamentaryCall, at time: TimeInterval) async throws {
        let day = call.matter.day
        guard Sitting(at: time).id == day else { throw DebateError.expired }
        try await sqliteTransaction(on: database) { db in
            guard let row = try await ParliamentaryRecord.find(day, on: db), row.started == nil,
                  row.reserved == call.turn.rawValue + 1, row.lines == call.previous,
                  row.members == call.cast, row.matter == call.matter else { throw DebateError.invalidTranscript }
            row.lines.append(line)
            if call.turn == .adjournment { row.started = time }
            try await row.update(on: db)
        }
    }

    func gallery(for day: Int, at time: TimeInterval) async throws -> ParliamentaryGallery? {
        let sitting = Sitting(at: time)
        guard Sitting.isSession(day), day <= sitting.id else { return nil }
        let clock = SittingClock(day)
        // Apply the same door time to the record, the minutes and the 3D route.
        guard time >= clock.galleryOpening else { return nil }
        if time >= clock.examination, let broadcast = try await broadcast(for: day), time >= broadcast.clock.started {
            return .broadcasting(broadcast)
        }
        // The waiting room uses the certified ballot alone. It cannot reserve a call.
        guard let poll = try await ConsultationRecord.query(on: database)
            .field(\.$poll).filter(\.$id == day).first()?.poll, poll.day == day,
              let question = poll.report(at: time)?.winner.question else { return nil }
        guard sitting.id == day, try await Self.hasActiveCase(in: sitting, on: database)
        else { return .unavailable(question: question) }
        return .waiting(question: question)
    }

    func galleryAccess(for day: Int, at time: TimeInterval) async throws -> GalleryAccess? {
        let sitting = Sitting(at: time)
        guard Sitting.isSession(day), day <= sitting.id else { return nil }
        if day < sitting.id {
            return try await hasArchivedBroadcast(for: day, at: time) ? .adjourned : nil
        }
        let clock = SittingClock(day)
        // Only the current sitting needs speech lengths to calculate adjournment.
        // Exclude unfinished transcripts and never load the private dossier here.
        if time >= clock.examination, let broadcast = try await broadcastClock(for: day), time >= broadcast.started {
            return time < broadcast.adjournedAt ? .live : .adjourned
        }
        guard try await Self.hasActiveCase(in: sitting, on: database) else { return nil }
        return time < clock.galleryOpening ? .scheduled(opensAt: clock.galleryOpening) : .open
    }

    // The quarter-hour indicates a preference. Vacant seats go to ordinary
    // ballots, while a delayed hearing occupies its actual slot, not its booking.
    private static func hasActiveCase(in sitting: Sitting, on db: any Database) async throws -> Bool {
        guard let schedule = try await ConsultationSchedule.find(sitting.id, on: db),
              schedule.suspension == nil else { return false }
        return try await AppointmentRecord.query(on: db).field(\.$id)
            .filter(\.$calledIn == sitting.id).first() == nil
    }

    func hasReplay(for day: Int, at time: TimeInterval) async throws -> Bool {
        let current = Sitting(at: time).id
        guard Sitting.isSession(day), time >= SittingClock(day).examination else { return false }
        // The clerk sets started only when filing the final speech. All speeches
        // are public by the end of the sitting, so archived links need no dossier.
        if day < current { return try await hasArchivedBroadcast(for: day, at: time) }
        return try await broadcastClock(for: day)?.canReplay(at: time) == true
    }

    // A pending reservation never authorizes a public read. Filter before decoding
    // the dossier or speeches, including on direct requests to the minutes.
    private func completed(_ day: Int) -> QueryBuilder<ParliamentaryRecord> {
        ParliamentaryRecord.query(on: database)
            .filter(\.$id == day).filter(\.$reserved == ParliamentaryTurn.allCases.count)
            .filter(\.$started != nil)
    }

    private func hasArchivedBroadcast(for day: Int, at time: TimeInterval) async throws -> Bool {
        guard let started = try await completed(day).field(\.$started).first()?.started else { return false }
        return started <= time
    }

    private func broadcastClock(for day: Int) async throws -> BroadcastClock? {
        guard let row = try await completed(day).field(\.$started).field(\.$lines).first(),
              let filedAt = row.started, row.lines.count == ParliamentaryTurn.allCases.count else { return nil }
        return BroadcastClock(day: day, lines: row.lines, filedAt: filedAt)
    }

    func broadcast(for day: Int) async throws -> ParliamentaryBroadcast? {
        guard let row = try await completed(day).first(),
              let started = row.started, row.matter.day == day else { return nil }
        return try ParliamentaryBroadcast(matter: row.matter,
                                          debate: .init(cast: row.members, lines: row.lines), started: started)
    }
}
