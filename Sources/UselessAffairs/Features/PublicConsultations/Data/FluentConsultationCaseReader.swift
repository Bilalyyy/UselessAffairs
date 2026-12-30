import Fluent
import Foundation

struct FluentConsultationCaseReader: ConsultationCaseReader {
    let database: any Database

    func status(for day: Int, at time: Double) async throws -> ConsultationCaseStatus? {
        // Publication and queue removal commit together. Use one snapshot so
        // a concurrent publication cannot leave the report between states.
        try await sqliteTransaction(on: database) { db in
            // The progress endpoint can be requested directly. A schedule also
            // exists for open polls, which have no public case yet.
            guard let ballot = try await ConsultationRecord.query(on: db)
                .field(\.$poll).filter(\.$id == day).first(), ballot.poll.closes <= time else { return nil }
            if let entry = try await PublishedDecreeRecord.query(on: db)
                .field(\.$id).filter(\.$reference == PublishedDecree.reference(for: day)).first() {
                return .published(publicationID: try entry.requireID())
            }
            guard let schedule = try await ConsultationSchedule.find(day, on: db) else { return nil }

            if schedule.suspension != nil {
                let id = Investigation.id(forConsultation: day)
                let examined = try await TreasuryEntryRecord.query(on: db).field(\.$number)
                    .filter(\.$investigationID == id).filter(\.$phase == .investigation).first() != nil
                return .suspended(examined: examined)
            }
            if schedule.ready == true { return .sealed }

            // A lease is sufficient to distinguish active work from a pause.
            // Never load private evidence, planner responses or ownership tokens.
            let id = Investigation.id(forConsultation: day)
            guard let record = try await InvestigationRecord.query(on: db)
                .field(\.$leaseUntil).filter(\.$id == id).first()
            else { return .awaitingReferral }

            // Screening is charged to the same file before the vote. It cannot prove that
            // the investigation has begun. A reservation proves an attempt, never success.
            let latest = try await TreasuryEntryRecord.query(on: db)
                .field(\.$resource).field(\.$recordedAt)
                .filter(\.$investigationID == id).filter(\.$phase == .investigation)
                .sort(\.$number, .descending).first()
            guard record.leaseUntil <= time else {
                return .referred(lastActivity: latest?.resource, pause: nil)
            }
            // Only a scheduled attempt can supply a review time. A lease expiry
            // says nothing about when the Minister will next read the file.
            let nextReview = schedule.nextAttempt > time ? schedule.nextAttempt : nil
            if Sitting.isSession(day), time < SittingClock(day).examination {
                return .referred(lastActivity: nil, pause: nil, nextReview: nextReview)
            }
            let since = max(schedule.nextAttempt - ConsultationSchedule.retryDelay, latest?.recordedAt ?? 0)
            let reason = try await pause(for: day, since: since, at: time, on: db)
            if reason == .nextSitting, Sitting.isSession(day), time < SittingClock(day).publication {
                return .referred(lastActivity: latest?.resource, pause: nil, nextReview: nextReview)
            }
            return .referred(lastActivity: latest?.resource, pause: reason, nextReview: nextReview)
        }
    }

    private func pause(for day: Int, since: Double, at time: Double, on db: any Database) async throws
        -> ConsultationCaseStatus.Pause {
        guard let incident = try await InvestigationIncidentRecord.query(on: db)
            .field(\.$cause).field(\.$switchingModel)
            .filter(\.$day == day).filter(\.$recordedAt >= since).filter(\.$recordedAt <= time)
            .sort(\.$id, .descending).first(), !incident.switchingModel else { return .nextSitting }

        switch incident.cause {
        case "repeatedQuery": return .duplicateSearch
        case "http_429": return .rateLimit
        case "invalidToolCall", "outputLimitReached", "invalidReason", "invalidSummary", "emptyReason", "reasonTooLong",
             "reasonContainsURL", "reasonContainsControls", "repeatedSummary", "repeatedArgument", "invalidArguments",
             "missingArguments", "invalidArgumentText", "thesisTooLong", "antithesisTooLong", "replyTooLong":
            return .proceduralReview
        case "modelBudgetExceeded":
            // A case limit does not replenish overnight. Verify today's shared ledger.
            let period = BudgetPeriod(Date(timeIntervalSince1970: time))
            guard let ledger = try await ResearchBudgetRecord.find(period.month, on: db)?.ledger,
                  ledger.day == period.day else { return .nextSitting }
            if !ledger.canCallModel { return .dailyAllowance }
            if Sitting.isSession(day), let release = ledger.deliberationsSuspendedUntil(in: period) {
                return .sittingAllowance(until: release)
            }
            return .nextSitting
        default: return .nextSitting
        }
    }
}
