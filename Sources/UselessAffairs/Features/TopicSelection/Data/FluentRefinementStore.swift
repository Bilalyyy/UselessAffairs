import Fluent
import Foundation

final class RefinementRecord: Model, @unchecked Sendable {
    static let schema = "reserve_refinements"
    @ID(custom: "day", generatedBy: .user) var id: Int?
    @Field(key: "origin") var origin: Int
    @Field(key: "candidate") var candidate: Int
    @Field(key: "stage") var stage: RefinementStage
    @Field(key: "job") var job: ReserveRefinement
    init() {}
}

struct CreateReserveRefinements: AsyncMigration {
    func prepare(on database: any Database) async throws {
        try await database.schema(RefinementRecord.schema)
            .field("day", .int, .identifier(auto: false))
            .field("origin", .int, .required)
            .field("candidate", .int, .required)
            .field("stage", .string, .required)
            .field("job", .json, .required)
            .unique(on: "origin", "candidate")
            .create()
    }

    func revert(on database: any Database) async throws {
        try await database.schema(RefinementRecord.schema).delete()
    }
}

struct FluentRefinementStore: RefinementStore {
    let database: any Database
    var now: @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 }

    func availability(on day: Int) async throws -> RefinementAvailability {
        if let record = try await RefinementRecord.find(Sitting.day(of: day), on: database) {
            // An in-flight provider call may already have spent its credit.
            // Only a committed draft can safely resume at the second call.
            // A pending draft from the previous office has incompatible
            // objectives. Keep it on file without spending a comparison call.
            guard record.stage == .drafted,
                  record.job.feedback != nil,
                  try await hasCapacity(day: day, calls: 1, at: now(), on: database) else { return .unavailable }
            return .resume(record.job)
        }
        return try await hasCapacity(day: day, calls: 2, at: now(), on: database) ? .start : .unavailable
    }

    private func hasCapacity(day: Int, calls: Int, at time: TimeInterval, on db: any Database) async throws -> Bool {
        guard Int(time / 86_400) == Sitting.day(of: day),
              let row = try await ConsultationRecord.query(on: db).field(\.$poll)
                .filter(\.$id == day).first()
        else { return false }
        let period = BudgetPeriod(Date(timeIntervalSince1970: time))
        var budget = try await ResearchBudgetRecord.find(period.month, on: db)?.ledger ?? ResearchBudget()
        try budget.start(period)
        guard budget.canRefine(during: row.poll, at: time, calls: calls) else { return false }
        let older = ConsultationSchedule.query(on: db).field(\.$id)
            .filter(\.$suspension == nil).filter(\.$id < day)
        if Sitting.isSession(day) {
            guard budget.availableCalls(in: period) >= calls + 2,
                  try await !FluentSessionAgenda.hasUnsealedHearing(on: db) else { return false }
            // Newly enqueued and legacy cases have a NULL publication flag.
            older.group(.or) { $0.filter(\.$ready == nil).filter(\.$ready == false) }
        }
        return try await older.first() == nil
    }

    // Drafts expire at midnight. Check at most one day of ballots under
    // the same write lock as the comparison debit, including the open poll.
    private func wasRecalled(_ job: ReserveRefinement, on day: Int, in db: any Database) async throws -> Bool {
        let workDay = Sitting.day(of: day)
        let polls = try await ConsultationRecord.query(on: db).field(\.$poll)
            .filter(\.$id <= day)
            .group(.or) {
                $0.filter(\.$id == workDay).filter(\.$id >= Sitting.firstEdition(on: workDay))
            }.all()
        return polls.contains { row in row.poll.options.contains { $0.admission == job.reference } }
    }

    func advance(_ job: ReserveRefinement, on day: Int, to stage: RefinementStage) async throws -> Bool {
        try await sqliteTransaction(on: database) { db in
            let timestamp = now()
            // A Sprite may have slept through midnight while a provider was replying.
            let workDay = Sitting.day(of: day)
            guard Int(timestamp / 86_400) == workDay else { return false }
            let existing = try await RefinementRecord.find(workDay, on: db)
            let record: RefinementRecord
            if stage == .drafting {
                guard existing == nil else { return false }
                record = RefinementRecord()
                record.id = workDay
                record.origin = job.origin
                record.candidate = job.candidate
            } else {
                guard let existing, existing.origin == job.origin, existing.candidate == job.candidate,
                      existing.stage.allows(stage) else { return false }
                record = existing
            }
            if stage == .comparing, try await wasRecalled(job, on: day, in: db) {
                record.stage = .retained
                try await record.update(on: db)
                return false
            }
            if stage == .drafting || stage == .comparing {
                let calls = stage == .drafting ? 2 : 1
                guard try await hasCapacity(day: day, calls: calls, at: timestamp, on: db) else { return false }
                try await updateBudget(on: db, timestamp: timestamp, .refinement(day: workDay))
            }
            record.stage = stage
            record.job = job
            try await record.save(on: db)
            return true
        }
    }
}
