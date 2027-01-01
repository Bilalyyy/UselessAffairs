import Fluent
import Foundation

struct AddTopicArchiveStage: AsyncMigration {
    func prepare(on database: any Database) async throws {
        // A null stage leaves existing editions eligible for bounded maintenance.
        try await database.schema(TopicRecord.schema).field("archive_stage", .string).update()
    }

    func revert(on database: any Database) async throws {
        try await database.schema(TopicRecord.schema).deleteField("archive_stage").update()
    }
}

extension TopicRecord {
    func compact(for poll: Consultation, retaining stock: Set<CandidateReference>? = nil) throws {
        var snapshot = edition
        archiveStage = try snapshot.compact(for: poll, retaining: stock)
        edition = snapshot
    }
}

struct FluentTopicArchive: Sendable {
    let database: any Database
    var now: @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 }

    // Maintenance has its own transaction. Recheck the ballot window under
    // the same lock as the writes, including after an upgrade or an outage.
    func maintain() async throws {
        try await sqliteTransaction(on: database) { db in
            let time = now()
            guard let last = try await ConsultationRecord.query(on: db).field(\.$id)
                .sort(\.$id, .descending).first()?.id else { return }
            let recent = try await FluentTopicStore.recentPolls(before: Int.max, at: time, on: db)
            let ids = recent.map(\.day)
            if !ids.isEmpty {
                let active = try await TopicRecord.reusable(on: db).filter(\.$id ~~ ids)
                    .group(.or) { $0.filter(\.$archiveStage == nil).filter(\.$archiveStage == .stock) }.all()
                if !active.isEmpty {
                    let jobs = try await RefinementRecord.query(on: db).filter(\.$origin ~~ ids).all()
                    let stock = try retainedStock(polls: recent, records: active, jobs: jobs, at: time)
                    try await trim(active, polls: recent, retaining: stock, at: time, on: db)
                }
            }

            // Include superseded selections between polls, even if they never
            // opened. Bound the backlog independently of the active window.
            let query = TopicRecord.reusable(on: db)
                .filter(\.$id <= last).filter(\.$busyUntil <= time)
                .group(.or) { $0.filter(\.$archiveStage == nil).filter(\.$archiveStage == .stock) }
            if !ids.isEmpty { query.filter(\.$id !~ ids) }
            let older = try await query.sort(\.$id).limit(16).all()
            guard !older.isEmpty else { return }
            let days = try older.map { try $0.requireID() }
            let polls = try await ConsultationRecord.query(on: db).field(\.$poll)
                .filter(\.$id ~~ days).all().map(\.poll)
            try await trim(older, polls: polls, retaining: [], at: time, on: db)
        }
    }

    private func retainedStock(polls: [Consultation], records: [TopicRecord],
                               jobs: [RefinementRecord], at time: TimeInterval) throws -> Set<CandidateReference> {
        // Earlier precedents were checked at nomination. Recheck intervening
        // ballots without loading the entire history during a write transaction.
        let history = polls.flatMap { poll in
            poll.options.map { ArchivedTopic(day: poll.day, topic: Topic(ballotQuestion: $0.question)) }
        }
        let pool = try FluentTopicStore.stockPool(polls: polls, records: records, jobs: jobs)
        var stock = UnseenStock()
        stock.fill(from: pool[...], history: history)
        var keep = Set(stock.entries.map(\.origin))
        // A pending revision is temporarily ineligible but still needs its source.
        for job in jobs where job.id == Int(time / 86_400) {
            switch job.stage {
            case .drafting, .drafted, .comparing:
                keep.insert(.init(day: job.origin, candidate: job.candidate))
            case .retained, .adopted: break
            }
        }
        return keep
    }

    private func trim(_ rows: [TopicRecord], polls: [Consultation], retaining stock: Set<CandidateReference>,
                      at time: TimeInterval, on db: any Database) async throws {
        let firstDay = try await FluentTopicStore.inauguralDay(for: polls, on: db)
        var byID: [Int: Consultation] = [:]
        for poll in polls {
            guard byID.updateValue(poll, forKey: poll.day) == nil else { throw EditorialError.staleEdition }
        }
        for row in rows where row.busyUntil <= time && row.archiveStage != .finalists {
            let id = try row.requireID()
            guard let poll = byID[id] else {
                // A newer ballot makes an unopened edition impossible to open.
                // Never discard an investigation's input, even on a delayed retry.
                guard row.archiveStage == nil, row.edition.day == id,
                      try await ConsultationRecord.query(on: db).field(\.$id).filter(\.$id == id).first() == nil,
                      try await ConsultationSchedule.find(id, on: db) == nil else { continue }
                try await row.delete(on: db)
                continue
            }
            if NationalReserve.allowsInauguralAppeals(poll, edition: row.edition, firstDay: firstDay),
               Int(time / 86_400) - Sitting.day(of: id) <= NationalReserve.retentionDays { continue }
            let previousCount = row.edition.topics.count
            let firstPass = row.archiveStage == nil
            try row.compact(for: poll, retaining: stock)
            if firstPass || row.edition.topics.count < previousCount {
                try await row.update(on: db)
            }
        }
    }
}
