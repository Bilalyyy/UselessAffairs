import Fluent
import Foundation

final class CitizenFilingRecord: Model, @unchecked Sendable {
    static let schema = "citizen_filings"
    @ID(custom: "ticket", generatedBy: .user) var id: UUID?
    @Field(key: "publication_id") var publicationID: Int
    @Field(key: "motion") var motion: CitizenMotion
    @Field(key: "attempts") var attempts: Int
    @Field(key: "busy_until") var busyUntil: Double
    @OptionalField(key: "closed_at") var closedAt: Double?
    @OptionalField(key: "answer") var answer: CitizenAnswer?
    @OptionalField(key: "pending") var pending: CitizenAnswer?
    init() {}
}

struct CreateCitizenFilings: AsyncMigration {
    func prepare(on database: any Database) async throws {
        try await database.schema(CitizenFilingRecord.schema)
            .field("ticket", .uuid, .identifier(auto: false), .references(AppointmentRecord.schema, "ticket"))
            .field("publication_id", .int, .required)
            .field("motion", .string, .required)
            .field("attempts", .int, .required)
            .field("busy_until", .double, .required)
            .field("closed_at", .double)
            .field("answer", .json)
            .unique(on: "publication_id", "motion")
            .create()
    }

    func revert(on database: any Database) async throws {
        try await database.schema(CitizenFilingRecord.schema).delete()
    }
}

struct FluentCitizenRegister: CitizenFilingWriter, CitizenProceedingReader, CitizenDocket {
    let database: any Database
    var now: @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 }

    private func filings(on db: any Database) -> QueryBuilder<CitizenFilingRecord> {
        CitizenFilingRecord.query(on: db)
            .join(AppointmentRecord.self, on: \CitizenFilingRecord.$id == \AppointmentRecord.$id)
    }

    // Concurrent submissions join a single public proceeding. The appointment
    // and its filing must commit together, with no orphaned seat on failure.
    func file(_ motion: CitizenMotion, publicationID: Int) async throws -> Appointment {
        try await sqliteTransaction(on: database) { db in
            if let existing = try await filings(on: db).filter(\.$publicationID == publicationID)
                .filter(\.$motion == motion).first() {
                return try existing.joined(AppointmentRecord.self).appointment()
            }
            guard publicationID > 0,
                  try await FluentPublishedDecreeReader(database: db).publication(id: publicationID)?.content != nil
            else { throw ConsultationError.unavailable }
            let appointment = try await FluentSessionAgenda.book(
                ticket: UUID(), publicationID: publicationID, procedure: motion.procedure, at: now(), on: db
            )
            let row = CitizenFilingRecord()
            row.id = appointment.ticket
            row.publicationID = publicationID
            row.motion = motion
            row.attempts = 0
            row.busyUntil = 0
            try await row.create(on: db)
            return appointment
        }
    }

    func proceedings(for publicationID: Int) async throws -> [CitizenProceeding] {
        try await filings(on: database).filter(\.$publicationID == publicationID).all().map { row in
            let appointment = try row.joined(AppointmentRecord.self).appointment()
            return CitizenProceeding(motion: row.motion, bookedFor: appointment.bookedFor,
                                     calledIn: appointment.calledIn,
                                     closedAt: row.closedAt.map(Date.init(timeIntervalSince1970:)),
                                     answer: row.answer, sealed: row.pending != nil)
        }
    }

    // A call survives a missed wake. Always resume the oldest handoff first,
    // even after its original quarter hour has ended.
    func next() async throws -> CitizenBrief? {
        guard let row = try await filings(on: database).filter(\.$closedAt == nil).filter(\.$pending == nil)
            .filter(AppointmentRecord.self, \.$calledIn != nil)
            .sort(AppointmentRecord.self, \.$calledIn).first(), row.busyUntil <= now() else { return nil }
        let appointment = try row.joined(AppointmentRecord.self).appointment()
        guard appointment.procedure == row.motion.procedure, appointment.publicationID == row.publicationID,
              let entry = try await FluentPublishedDecreeReader(database: database).publication(id: row.publicationID),
              let decree = entry.content else { throw ConsultationError.unavailable }
        return CitizenBrief(ticket: appointment.ticket, attempt: row.attempts + 1, motion: row.motion,
                            title: entry.title, decree: decree, sitting: appointment.bookedFor)
    }

    func reserve(_ brief: CitizenBrief) async throws -> Bool {
        try await sqliteTransaction(on: database) { db in
            let time = now()
            guard let row = try await filings(on: db).filter(\.$id == brief.ticket)
                .filter(AppointmentRecord.self, \.$calledIn != nil).first(),
                  row.motion == brief.motion, row.closedAt == nil, row.pending == nil, row.busyUntil <= time,
                  row.attempts + 1 == brief.attempt, brief.attempt <= HearCitizenMotion.maximumAttempts
            else { return false }
            // Historical decrees predate quarter-hour pacing. Their reviews
            // still draw from the current sitting and the original case account.
            guard try await FluentSessionAgenda.availableCalls(at: time, on: db) > 0 else { return false }
            try await updateBudget(on: db, timestamp: time, .investigate(
                id: Investigation.id(forConsultation: brief.decree.day), resource: .deliberation
            ))
            row.attempts = brief.attempt
            row.busyUntil = time + 150
            try await row.update(on: db)
            return true
        }
    }

    func finish(_ brief: CitizenBrief, answer: CitizenAnswer?, publishAt: TimeInterval? = nil) async throws -> Bool {
        try answer?.validate(for: brief.motion)
        return try await sqliteTransaction(on: database) { db in
            let time = now()
            guard let row = try await CitizenFilingRecord.find(brief.ticket, on: db),
                  row.closedAt == nil, row.pending == nil, row.motion == brief.motion else { return false }
            // A late provider response cannot supersede a newer reservation.
            // After a crash on the final attempt, only an expired lease can close the file.
            let current = row.attempts > 0 && row.attempts == brief.attempt
            let exhausted = answer == nil && row.attempts == HearCitizenMotion.maximumAttempts
                && brief.attempt == row.attempts + 1 && row.busyUntil <= time
            guard current || exhausted else { return false }
            if let publishAt, let answer {
                row.pending = answer
                row.busyUntil = publishAt
                try await row.update(on: db)
                return true
            }
            row.answer = answer
            row.closedAt = time
            row.busyUntil = 0
            try await row.update(on: db)
            return true
        }
    }
}
