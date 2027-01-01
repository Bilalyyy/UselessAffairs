import Fluent
import FluentSQLiteDriver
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

    fileprivate var broadcastClock: BroadcastClock? {
        guard let day = id, let started, let lines = $lines.value,
              lines.count == ParliamentaryTurn.allCases.count else { return nil }
        return BroadcastClock(day: day, lines: lines, filedAt: started)
    }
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
            guard case .available(let timeout) = turn.window(at: time, in: period, budget: budget) else { return nil }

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

    func publicationID(for day: Int) async throws -> Int? {
        try await PublishedDecreeRecord.publicationID(for: day, on: database)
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
        if let reason = try await closure(in: sitting, at: time) {
            return .closed(question: question, reason: reason)
        }
        return .waiting(question: question)
    }

    func galleryAccess(for day: Int, at time: TimeInterval) async throws -> GalleryAccess? {
        let sitting = Sitting(at: time)
        guard Sitting.isSession(day), day <= sitting.id else { return nil }
        if day < sitting.id {
            return try await hasReplay(for: day, at: time) ? .adjourned : nil
        }
        let clock = SittingClock(day)
        // Only the current sitting needs speech lengths to calculate adjournment.
        // Exclude unfinished transcripts and never load the private dossier here.
        if time >= clock.examination,
           let broadcast = try await timings(for: [day], current: day).first()?.broadcastClock,
           time >= broadcast.started {
            return time < broadcast.adjournedAt ? .live : .adjourned
        }
        guard try await Self.hasActiveCase(in: sitting, on: database) else { return nil }
        if let reason = try await closure(in: sitting, at: time) { return .closed(reason) }
        return time < clock.galleryOpening ? .scheduled(opensAt: clock.galleryOpening) : .open
    }

    // Missing briefs can still arrive. The quarter's allowance and the time
    // left to reserve the remaining turns can only decrease until publication.
    private func closure(in sitting: Sitting, at time: TimeInterval) async throws -> GalleryClosure? {
        let period = BudgetPeriod(Date(timeIntervalSince1970: time))
        var budget = try await ResearchBudgetRecord.find(period.month, on: database)?.ledger ?? ResearchBudget()
        try budget.start(period)
        let row = try await ParliamentaryRecord.query(on: database)
            .field(\.$reserved).field(\.$lines).filter(\.$id == sitting.id).first()
        let filed = row?.lines.count ?? 0
        guard let next = ParliamentaryTurn(rawValue: filed) else { return nil }
        if let row, row.reserved > filed {
            // The in-flight turn has already been paid for. Leave time for
            // its response and local commit before treating it as abandoned.
            let last = try await TreasuryEntryRecord.query(on: database)
                .filter(\.$investigationID == Investigation.id(forConsultation: sitting.id))
                .filter(\.$phase == .parliament).max(\.$recordedAt)
            if let last, time - last > ParliamentaryTurn.filingGrace { return .interrupted }
            return nil
        }
        if case .closed(let reason) = next.window(at: time, in: period, budget: budget) { return reason }
        return nil
    }

    // The quarter-hour indicates a preference. Vacant seats go to ordinary
    // ballots, while a delayed hearing occupies its actual slot, not its booking.
    private static func hasActiveCase(in sitting: Sitting, on db: any Database) async throws -> Bool {
        guard let schedule = try await ConsultationSchedule.find(sitting.id, on: db),
              schedule.suspension == nil else { return false }
        return try await AppointmentRecord.query(on: db).field(\.$id)
            .filter(\.$calledIn == sitting.id).first() == nil
    }

    func replayableDays(among days: Set<Int>, at time: TimeInterval) async throws -> Set<Int> {
        let current = Sitting(at: time).id
        let eligible = days.filter { Sitting.isSession($0) && time >= SittingClock($0).examination }
        guard !eligible.isEmpty else { return [] }

        var available = Set<Int>()
        for row in try await timings(for: eligible, current: current).all() {
            guard let day = row.id, let started = row.started, started <= time else { continue }
            if day == current, row.broadcastClock?.canReplay(at: time) != true { continue }
            available.insert(day)
        }
        return available
    }

    // Only a page containing the current sitting needs speech lengths for the release clock.
    private func timings(for days: Set<Int>, current: Int) -> QueryBuilder<ParliamentaryRecord> {
        let query = completed().filter(\.$id ~~ Array(days)).field(\.$id).field(\.$started)
        if days.contains(current) { query.field(\.$lines) }
        return query
    }

    func completed() -> QueryBuilder<ParliamentaryRecord> {
        // Fluent cannot check a JSON array's length or a nested sitting ID without
        // fetching the transcript and private dossier. Reject inconsistent rows in
        // SQLite for both the register links and direct requests to the gallery.
        let matchesSitting: SQLQueryString = """
            CASE WHEN json_valid(lines) AND json_valid(matter)
                 THEN json_array_length(lines) = reserved AND json_extract(matter, '$.day') = parliamentary_broadcasts.day
                 ELSE 0 END
            """
        return ParliamentaryRecord.query(on: database)
            .filter(\.$reserved == ParliamentaryTurn.allCases.count)
            .filter(\.$started != nil)
            .filter(.custom(matchesSitting))
    }

    func broadcast(for day: Int) async throws -> ParliamentaryBroadcast? {
        guard let row = try await completed().filter(\.$id == day).first(),
              let started = row.started, row.matter.day == day else { return nil }
        return try ParliamentaryBroadcast(matter: row.matter,
                                          debate: .init(cast: row.members, lines: row.lines), started: started)
    }
}
