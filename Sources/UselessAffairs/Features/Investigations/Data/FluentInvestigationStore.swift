import Fluent
import FluentSQLiteDriver
import Foundation

struct FluentInvestigationStore: InvestigationStore {
    let database: any Database
    private let now: @Sendable () -> TimeInterval
    private let leaseDuration: TimeInterval
    var heartbeatInterval: Duration { .seconds(leaseDuration / 3) }

    init(
        database: any Database, leaseDuration: TimeInterval = 60,
        now: @escaping @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 }
    ) {
        self.leaseDuration = leaseDuration
        self.database = database
        self.now = now
    }

    func acquire(_ seed: Investigation) async throws -> InvestigationSession {
        try await transaction { db in
            let record: InvestigationRecord
            if let existing = try await InvestigationRecord.find(seed.id, on: db) {
                if existing.progress.isComplete {
                    return existing.session
                }
                guard existing.leaseUntil <= now() else { throw InvestigationError.alreadyRunning }
                record = existing
            } else {
                guard seed.canStart else { throw InvestigationError.noObservations }
                record = InvestigationRecord()
                record.id = seed.id
                record.snapshot = seed
                record.progress = .pending
            }

            // SQLite rejects a stale read transaction attempting to become a writer.
            // No planner or tool runs until this transaction has committed.
            record.leaseToken = UUID().uuidString
            record.leaseUntil = now() + leaseDuration
            try await record.save(on: db)
            return record.session
        }
    }

    func renew(_ session: InvestigationSession) async throws {
        try await transaction { db in
            let record = try await ownedRecord(session, on: db)
            record.leaseUntil = now() + leaseDuration
            try await record.update(on: db)
        }
    }

    // Both case and account reservations use the same short SQLite transaction.
    // Read the provider before entering this transaction, never during a retry.
    private func updateBudget(
        on db: any Database, _ change: (inout ResearchBudget, BudgetPeriod) throws -> Void
    ) async throws -> Int {
        let period = BudgetPeriod(Date(timeIntervalSince1970: now()))
        let existing = try await ResearchBudgetRecord.find(period.month, on: db)
        let record = existing ?? ResearchBudgetRecord()
        var budget = existing?.ledger ?? ResearchBudget()
        try budget.start(period)
        try change(&budget, period)
        record.id = period.month
        record.ledger = budget
        try await record.save(on: db)
        return budget.remaining(period)
    }

    func reconcile(_ quota: SearchQuota, in session: InvestigationSession) async throws -> Int {
        try await transaction { db in
            _ = try await ownedRecord(session, on: db)
            return try await updateBudget(on: db) { budget, _ in budget.reconcile(quota) }
        }
    }

    func updateUsage(from expected: ModelUsage, to usage: ModelUsage, in session: InvestigationSession) async throws {
        try await transaction { db in
            let record = try await ownedRecord(session, on: db, including: .usage)
            guard (record.modelUsage ?? .zero) == expected else { throw InvestigationError.leaseLost }
            // Settlement only reduces the token reservation. Each outgoing
            // model attempt counts once even if the response is lost.
            if usage.tokens > expected.tokens {
                _ = try await updateBudget(on: db) { budget, _ in try budget.reserveModelCall() }
            }
            record.modelUsage = usage
            try await record.update(on: db)
        }
    }

    private enum Projection { case lease, usage, progress }

    private func ownedRecord(
        _ session: InvestigationSession, on db: any Database, including projection: Projection = .lease
    ) async throws -> InvestigationRecord {
        // A heartbeat must not deserialize the source snapshot or ranking.
        // Completion clears the token, so a completed session can never write.
        guard !session.token.isEmpty else { throw InvestigationError.leaseLost }
        let query = InvestigationRecord.query(on: db)
            .filter(\.$id == session.investigation.id)
            .filter(\.$leaseToken == session.token)
            .field(\.$id)
            .field(\.$leaseUntil)
        switch projection {
        case .lease: break
        case .usage: query.field(\.$modelUsage)
        case .progress: query.field(\.$progress)
        }
        guard let record = try await query.first(), record.leaseUntil > now() else {
            throw InvestigationError.leaseLost
        }
        return record
    }

    func save(_ progress: InvestigationProgress, in session: InvestigationSession) async throws {
        try await transaction { db in
            let record = try await ownedRecord(session, on: db, including: .progress)
            guard record.progress.canAdvance(to: progress, for: session.investigation) else {
                throw InvestigationError.invalidCheckpoint
            }
            if case .requested = progress.steps.last {
                _ = try await updateBudget(on: db) { budget, period in try budget.reserveSearch(period) }
            }
            record.progress = progress
            record.leaseUntil = progress.isComplete ? 0 : now() + leaseDuration
            if progress.isComplete { record.leaseToken = "" }
            try await record.update(on: db)
        }
    }

    func release(_ session: InvestigationSession) async throws {
        guard !session.token.isEmpty else { return }
        // A delayed cleanup must never clear the next worker's lease.
        try await transaction { db in
            try await InvestigationRecord.query(on: db)
                .filter(\.$id == session.investigation.id)
                .filter(\.$leaseToken == session.token)
                .set(\.$leaseUntil, to: 0)
                .set(\.$leaseToken, to: "")
                .update()
        }
    }

    // SQLite can reject a concurrent read-to-write upgrade. Retry the whole
    // short transaction against a fresh snapshot, never a planner or tool call.
    private func transaction<T: Sendable>(
        _ operation: @escaping @Sendable (any Database) async throws -> T
    ) async throws -> T {
        var retries = 0
        while true {
            do {
                return try await database.transaction(operation)
            } catch let error as SQLiteError where retries < 5 {
                switch error.reason {
                case .busy, .busyInRecovery, .busyInSnapshot, .busyTimeout, .locked, .lockedBySharedCache:
                    try await Task.sleep(for: .milliseconds(10 << retries))
                    retries += 1
                default:
                    throw error
                }
            }
        }
    }
}

private extension InvestigationRecord {
    var session: InvestigationSession {
        InvestigationSession(
            investigation: snapshot, progress: progress, token: leaseToken, modelUsage: modelUsage ?? .zero
        )
    }
}
