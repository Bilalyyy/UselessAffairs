import Fluent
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
        try await sqliteTransaction(on: database) { db in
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
        try await sqliteTransaction(on: database) { db in
            let record = try await ownedRecord(session, on: db)
            record.leaseUntil = now() + leaseDuration
            try await record.update(on: db)
        }
    }

    func reconcile(_ quota: SearchQuota, in session: InvestigationSession) async throws -> Int {
        try await sqliteTransaction(on: database) { db in
            _ = try await ownedRecord(session, on: db)
            return try await updateBudget(
                on: db, timestamp: now(), .reconcile(quota),
                session: Investigation.sessionID(session.investigation.id) != nil,
                closingCalls: session.investigation.webMission(after: session.progress).closingCalls
            )
        }
    }

    func updateUsage(from expected: ModelUsage, to usage: ModelUsage, in session: InvestigationSession) async throws {
        try await sqliteTransaction(on: database) { db in
            let record = try await ownedRecord(session, on: db, including: .usage)
            guard (record.modelUsage ?? .zero) == expected else { throw InvestigationError.leaseLost }
            // Settlement only reduces the token reservation. Each outgoing
            // model attempt counts once even if the response is lost.
            if usage.tokens > expected.tokens {
                try await updateBudget(
                    on: db, timestamp: now(), .investigate(id: session.investigation.id, resource: .deliberation)
                )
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

    func mayAbstain(in session: InvestigationSession) async throws -> Bool {
        try await mayAbstain(in: session, on: database)
    }

    private func mayAbstain(in session: InvestigationSession, on db: any Database) async throws -> Bool {
        guard let day = session.investigation.consultationDay else { return false }
        // Session keys multiply the number of journals per day. Index only
        // exceptional open decisions and keep reading pre-upgrade daily files.
        let radius = Investigation.abstentionInterval - 1
        if try await OpenDecisionDay.query(on: db)
            .filter(\.$id >= day - radius).filter(\.$id <= day + radius).first() != nil { return false }
        let ids = session.investigation.neighbouringConsultations
        // The final checkpoint precedes publication. Count it even if a worker
        // is interrupted before the public record can be written.
        let neighbours = try await InvestigationRecord.query(on: db)
            .field(\.$progress).filter(\.$id ~~ ids).all()
        return !neighbours.contains { $0.progress.leavesDebateOpen }
    }

    func save(_ progress: InvestigationProgress, in session: InvestigationSession) async throws {
        try await sqliteTransaction(on: database) { db in
            let record = try await ownedRecord(session, on: db, including: .progress)
            guard record.progress.canAdvance(to: progress, for: session.investigation) else {
                throw InvestigationError.invalidCheckpoint
            }
            if progress.leavesDebateOpen {
                guard try await mayAbstain(in: session, on: db) else { throw InvestigationError.invalidCheckpoint }
                if let edition = Investigation.sessionID(session.investigation.id) {
                    let marker = OpenDecisionDay()
                    marker.id = Sitting.day(of: edition)
                    try await marker.create(on: db)
                }
            }
            if case .requested = progress.steps.last {
                try await updateBudget(
                    on: db, timestamp: now(), .investigate(id: session.investigation.id, resource: .search)
                )
            }
            record.progress = progress
            record.leaseUntil = progress.isComplete ? 0 : now() + leaseDuration
            if progress.isComplete { record.leaseToken = "" }
            try await record.update(on: db)
        }
    }

    func markBlockedSearch(step: Int, in session: InvestigationSession) async throws {
        try await sqliteTransaction(on: database) { db in
            let record = try await ownedRecord(session, on: db, including: .progress)
            try record.progress.markBlockedSearch(step: step)
            try await record.update(on: db)
        }
    }

    func release(_ session: InvestigationSession) async throws {
        guard !session.token.isEmpty else { return }
        // A delayed cleanup must never clear the next worker's lease.
        try await sqliteTransaction(on: database) { db in
            try await InvestigationRecord.query(on: db)
                .filter(\.$id == session.investigation.id)
                .filter(\.$leaseToken == session.token)
                .set(\.$leaseUntil, to: 0)
                .set(\.$leaseToken, to: "")
                .update()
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
