import Fluent
import Foundation

struct FluentReviewDocket: ReviewDocket, ReviewReader {
    let database: any Database
    var now: @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 }

    func reviews(for publicationID: Int) async throws -> [RecordedReview] {
        try await MinisterialReviewRecord.query(on: database)
            .filter(\.$publicationID == publicationID).filter(\.$closedAt != nil)
            .sort(\.$revision).all().compactMap { row in
                guard case .issued(let order) = row.resolution, let time = row.closedAt else { return nil }
                return RecordedReview(revision: row.revision, recordedAt: Date(timeIntervalSince1970: time), order: order)
            }
    }

    // Read a bounded set of recent decrees and recent additions to older files.
    // Fetch only IDs for the ranking metadata, not the entire history of orders.
    private static func choose(on db: any Database) async throws -> ReviewSelection? {
        let recent = try await PublishedDecreeRecord.query(on: db).field(\.$id)
            .filter(\.$content != nil).sort(\.$id, .descending).limit(ReviewSelection.window).all()
        let additions = try await CitizenFilingRecord.query(on: db).field(\.$publicationID)
            .filter(\.$answer != nil).sort(\.$closedAt, .descending).sort(\.$publicationID, .descending)
            .limit(ReviewSelection.window).all()
        let ids = Array(Set(recent.compactMap(\.id) + additions.map(\.publicationID)))
        guard !ids.isEmpty else { return nil }
        let entries = try await PublishedDecreeRecord.query(on: db).filter(\.$id ~~ ids)
            .sort(\.$id, .descending).all().map(PublishedDecree.init)
        let signed = try await CitizenFilingRecord.query(on: db).field(\.$publicationID)
            .filter(\.$publicationID ~~ ids).filter(\.$answer != nil).all()
        let history = try await MinisterialReviewRecord.query(on: db)
            .field(\.$publicationID).field(\.$revision).filter(\.$publicationID ~~ ids).all()
        var examined: [Int: Set<Int>] = [:]
        for item in history { examined[item.publicationID, default: []].insert(item.revision) }
        let counts = Dictionary(grouping: signed, by: \.publicationID).mapValues(\.count)
        return ReviewSelection.choose(from: entries, answers: counts, examined: examined)
    }

    func schedule(for sitting: Sitting) async throws -> Bool {
        guard sitting.procedure == .exOfficio else { return false }
        return try await sqliteTransaction(on: database) { db in
            let time = now()
            guard Sitting(at: time).next == sitting,
                  try await !FluentSessionAgenda.hasEdition(sitting, on: db) else { return false }
            if try await FluentSessionAgenda.reserved(for: sitting, on: db) { return true }
            // Do not build up a second queue while a delayed review is still open.
            guard try await MinisterialReviewRecord.query(on: db).filter(\.$closedAt == nil).first() == nil,
                  let choice = try await Self.choose(on: db) else { return false }
            let appointment = try await FluentSessionAgenda.book(
                ticket: UUID(), publicationID: choice.publicationID, procedure: .exOfficio, at: time, on: db
            )
            guard appointment.bookedFor == sitting.id else { throw ConsultationError.invalidSlate }
            let row = MinisterialReviewRecord()
            row.id = appointment.ticket
            row.publicationID = choice.publicationID
            row.revision = choice.revision
            row.relatedID = choice.relatedID
            row.attempts = 0
            row.busyUntil = 0
            try await row.create(on: db)
            return true
        }
    }

    private func answers(for id: Int, on db: any Database) async throws -> [CitizenMotion: CitizenAnswer] {
        let rows = try await CitizenFilingRecord.query(on: db).filter(\.$publicationID == id)
            .filter(\.$closedAt != nil).all()
        var answers: [CitizenMotion: CitizenAnswer] = [:]
        for row in rows { answers[row.motion] = row.answer }
        return answers
    }

    func next() async throws -> ReviewBrief? {
        let pending = try await MinisterialReviewRecord.query(on: database)
            .join(AppointmentRecord.self, on: \MinisterialReviewRecord.$id == \AppointmentRecord.$id)
            .filter(\.$closedAt == nil).filter(AppointmentRecord.self, \.$calledIn != nil).first()
        guard let row = pending, row.pending == nil, row.busyUntil <= now() else { return nil }
        let appointment = try row.joined(AppointmentRecord.self).appointment()
        let reader = FluentPublishedDecreeReader(database: database)
        guard appointment.procedure == .exOfficio, appointment.publicationID == row.publicationID,
              let publication = try await reader.publication(id: row.publicationID) else {
            throw ConsultationError.unavailable
        }
        var related: PublishedDecree?
        if let id = row.relatedID { related = try await reader.publication(id: id) }
        return try await ReviewBrief(
            sitting: appointment.bookedFor, ticket: appointment.ticket, attempt: row.attempts + 1,
            publication: publication, answers: answers(for: row.publicationID, on: database),
            previous: reviews(for: row.publicationID), related: related, previousRejection: row.rejection
        )
    }

    func reserve(_ brief: ReviewBrief) async throws -> Bool {
        try await sqliteTransaction(on: database) { db in
            let time = now()
            guard let row = try await MinisterialReviewRecord.find(brief.ticket, on: db),
                  row.publicationID == brief.publicationID, row.closedAt == nil, row.pending == nil, row.busyUntil <= time,
                  row.attempts + 1 == brief.attempt, brief.attempt <= ReviewDecrees.maximumAttempts,
                  try await answers(for: row.publicationID, on: db).count == brief.revision else { return false }
            // Before the first debit the booking can absorb a new filing. Once
            // charged, retries and the fallback index belong to that revision.
            if row.attempts > 0 && row.revision != brief.revision {
                try await row.close(.superseded, at: time, on: db)
                return false
            }
            guard row.rejection == brief.previousRejection,
                  try await FluentSessionAgenda.availableCalls(at: time, on: db) > 0,
                  let entry = try await FluentPublishedDecreeReader(database: db).publication(id: row.publicationID),
                  let id = entry.investigationID else { return false }
            try await updateBudget(on: db, timestamp: time, .investigate(id: id, resource: .deliberation))
            row.revision = brief.revision
            row.attempts = brief.attempt
            row.busyUntil = time + 150
            try await row.update(on: db)
            return true
        }
    }

    func recordRejection(_ rejection: ReviewRejection, for brief: ReviewBrief) async throws -> Bool {
        try await sqliteTransaction(on: database) { db in
            guard let row = try await MinisterialReviewRecord.find(brief.ticket, on: db),
                  row.publicationID == brief.publicationID, row.closedAt == nil, row.pending == nil,
                  row.revision == brief.revision, row.attempts == brief.attempt, row.attempts > 0
            else { return false }
            guard try await answers(for: row.publicationID, on: db).count == row.revision else {
                try await row.close(.superseded, at: now(), on: db)
                return false
            }
            // Keep the lease and the last actionable correction across interruptions.
            // Only a new rejection or the end of this revision replaces it.
            row.rejection = rejection
            try await row.update(on: db)
            return true
        }
    }

    func finish(_ brief: ReviewBrief, resolution: ReviewResolution, publishAt: TimeInterval? = nil) async throws -> Bool {
        try await sqliteTransaction(on: database) { db in
            let time = now()
            guard let row = try await MinisterialReviewRecord.find(brief.ticket, on: db),
                  row.publicationID == brief.publicationID, row.closedAt == nil, row.pending == nil else { return false }
            let exhausted = resolution == .failed && row.attempts == ReviewDecrees.maximumAttempts &&
                brief.attempt == row.attempts + 1 && row.busyUntil <= time
            guard exhausted || (row.attempts > 0 && row.attempts == brief.attempt && row.revision == brief.revision)
            else { return false }
            // A new citizen order during inference supersedes the brief. Close
            // this version silently and let the next sitting examine the new one.
            let current = try await answers(for: row.publicationID, on: db).count == row.revision
            if current, let publishAt {
                row.pending = resolution
                row.busyUntil = publishAt
                try await row.update(on: db)
                return true
            }
            try await row.close(current ? resolution : .superseded, at: time, on: db)
            return current
        }
    }
}
