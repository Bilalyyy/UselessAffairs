import Fluent
import Foundation

struct FluentWinningCaseQueue: WinningCaseQueue {
    let database: any Database
    var noticeTarget: NoticeTarget? = nil
    var now: @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 }

    // Scheduling hint only. Ownership still requires the transactional claim below.
    func hasDueCase() async throws -> Bool {
        try await ConsultationSchedule.query(on: database).field(\.$id)
            .filter(\.$suspension == nil).filter(\.$nextAttempt <= now()).first() != nil
    }

    func claimNext() async throws -> CaseClaim? {
        try await sqliteTransaction(on: database) { db in
            let timestamp = now()
            // Do this before the claim, including wakes with a deferred or empty queue.
            // Later provider failures cannot roll back the removal of closed markers.
            try await ParticipationRecord.clearAfterClosure(at: timestamp, on: db)
            // Claim sealed work before attempting publication. A bad journal must
            // not roll back marker cleanup or sit permanently at the head of the queue.
            guard let entry = try await ConsultationSchedule.query(on: db)
                .filter(\.$suspension == nil).filter(\.$nextAttempt <= timestamp)
                .sort(\.$ready, .descending).sort(\.$nextAttempt).sort(\.$id).first() else { return nil }
            let day = try entry.requireID()
            // Defer this job before provider access. A failed run cannot starve
            // later ballots. The investigation lease protects long-running work.
            // Anchor the next reading to the quarter hour, even when a wake starts a few seconds late.
            let milestone = Sitting.isSession(day) ? SittingClock(day).nextMilestone(after: timestamp) : nil
            entry.nextAttempt = milestone ?? (timestamp + ConsultationSchedule.retryDelay)
            try await entry.update(on: db)
            return CaseClaim(day: day, retryAt: entry.nextAttempt, sealed: entry.ready == true)
        }
    }

    func suspend(_ claim: CaseClaim, reason: CaseSuspension) async throws {
        try await sqliteTransaction(on: database) { db in
            guard let entry = try await ConsultationSchedule.find(claim.day, on: db),
                  entry.matches(claim) else { return }
            let id = Investigation.id(forConsultation: claim.day)
            // A damaged journal must not have to decode successfully to be parked.
            let query = InvestigationRecord.query(on: db).field(\.$leaseUntil).filter(\.$id == id)
            if reason == .allowance { query.field(\.$progress) }
            if let record = try await query.first() {
                guard record.leaseUntil <= now() else { return }
                if reason == .allowance && record.progress.isComplete { return }
            }
            entry.suspension = reason
            try await entry.update(on: db)
        }
    }

    func prepare(_ claim: CaseClaim) async throws -> WinningCase? {
        do {
            return try await transfer(claim)
        } catch FluentError.invalidField(let name, _, _) where ["edition", "snapshot", "progress", "model_usage"].contains(name) {
            throw InvestigationError.invalidCheckpoint
        } catch let error as any DatabaseError where error.isConstraintFailure {
            // Replaying an inconsistent ledger cannot repair a duplicate civic charge.
            throw InvestigationError.invalidCheckpoint
        }
    }

    private func transfer(_ claim: CaseClaim) async throws -> WinningCase? {
        let day = claim.day
        return try await sqliteTransaction(on: database) { db in
            guard let entry = try await ConsultationSchedule.find(day, on: db),
                  entry.matches(claim) else { return nil }
            // A retry or a month boundary can separate the claim from the
            // actual transfer. Date the charge in the transaction that posts it.
            let timestamp = now()
            var item = try await winningCase(day: day, at: timestamp, on: db)
            let existing = try await InvestigationRecord.find(item.seed.id, on: db)
            if claim.sealed && existing?.progress.isComplete != true { throw InvestigationError.invalidCheckpoint }
            if let existing {
                guard existing.snapshot == item.seed,
                      existing.progress.steps.starts(with: item.initial.steps) else {
                    throw InvestigationError.invalidCheckpoint
                }
                if existing.progress.isComplete {
                    // A previous worker may have stopped after its final checkpoint.
                    try await publishAndFinish(item, record: existing, on: db)
                    return nil
                }
                if existing.leaseUntil > timestamp { return nil }
                let blocked = try await blockedSearch(in: existing.progress, day: day, on: db)
                item.prepareForResume(at: existing.progress, blockedSearch: blocked)
            } else {
                let record = InvestigationRecord()
                record.id = item.seed.id
                record.snapshot = item.seed
                record.progress = item.initial
                record.leaseToken = ""
                record.leaseUntil = 0
                try await record.create(on: db)
                // Settle the certified count once, on transfer to the case file.
                // No live turnout or individual vote timestamps enter the journal.
                try await FluentTreasury(database: db).post(
                    .counting(accepted: item.acceptedBallots),
                    for: item.seed.id,
                    at: Date(timeIntervalSince1970: timestamp)
                )
            }
            if Sitting.isSession(day), timestamp < SittingClock(day).examination { return nil }
            return item
        }
    }

    private func winningCase(day: Int, at timestamp: TimeInterval, on db: any Database) async throws -> WinningCase {
        // Never load the ballot signing key into an investigation.
        let poll = try await ConsultationRecord.query(on: db)
            .field(\.$poll).filter(\.$id == day).first()?.poll
        let edition = try await TopicRecord.query(on: db)
            .field(\.$edition).filter(\.$id == day).first()?.edition
        guard let poll, let edition else { throw ConsultationError.unavailable }
        return try WinningCase(poll: poll, edition: edition, now: timestamp)
    }

    private func blockedSearch(in progress: InvestigationProgress, day: Int, on db: any Database) async throws -> Bool {
        guard case .received = progress.steps.last else { return false }
        let step = progress.steps.count + 1
        if progress.blockedSearchStep == step { return true }
        // Older releases recorded the refusal only in the private diagnostic journal.
        return try await InvestigationIncidentRecord.query(on: db)
            .field(\.$id)
            .filter(\.$day == day)
            .filter(\.$step == step)
            .filter(\.$stage == InvestigationDiagnostics.Stage.validation.rawValue)
            .filter(\.$action == InvestigationAction.searchWeb.rawValue)
            .filter(\.$cause == InvestigationProgress.EvidenceIssue.repeatedQuery.rawValue)
            .filter(\.$switchingModel == false).first() != nil
    }

    func finish(_ item: WinningCase) async throws {
        try await sqliteTransaction(on: database) { db in
            guard let record = try await InvestigationRecord.find(item.seed.id, on: db),
                  record.progress.isComplete else { throw InvestigationError.invalidCheckpoint }
            try await publishAndFinish(item, record: record, on: db)
        }
    }

    // Publication, its charge and removal from the queue commit together.
    private func publishAndFinish(
        _ item: WinningCase, record: InvestigationRecord, on db: any Database
    ) async throws {
        let time = now()
        if Sitting.isSession(item.day), let publication = SittingClock(item.day).release(after: time) {
            // The completed journal is already durable. Never duplicate its contents or rerun the model.
            guard let row = try await ConsultationSchedule.find(item.day, on: db) else { return }
            row.nextAttempt = publication
            row.ready = true
            try await row.update(on: db)
            return
        }
        let issuedAt = Date(timeIntervalSince1970: time)
        try await FluentDecreePublisher.publish(
            item, record: record, at: issuedAt, noticeTarget: noticeTarget, on: db
        )
        try await ConsultationSchedule.query(on: db).filter(\.$id == item.day).delete()
    }
}
