import Fluent
import Foundation

final class AppointmentRecord: Model, @unchecked Sendable {
    static let schema = "session_appointments"
    @ID(custom: "ticket", generatedBy: .user) var id: UUID?
    @Field(key: "publication_id") var publicationID: Int
    @Field(key: "procedure") var procedure: Procedure
    @Field(key: "queue") var queue: Procedure.Queue
    @Field(key: "booked_for") var bookedFor: Int
    @OptionalField(key: "called_in") var calledIn: Int?
    init() {}

    func appointment() throws -> Appointment {
        try Appointment(ticket: requireID(), publicationID: publicationID, procedure: procedure,
                        bookedFor: bookedFor, calledIn: calledIn)
    }
}

struct CreateSessionAppointments: AsyncMigration {
    func prepare(on database: any Database) async throws {
        try await database.schema(AppointmentRecord.schema)
            .field("ticket", .uuid, .identifier(auto: false))
            .field("publication_id", .int, .required)
            .field("procedure", .string, .required)
            .field("queue", .string, .required)
            .field("booked_for", .int, .required)
            .field("called_in", .int)
            .unique(on: "booked_for")
            .unique(on: "called_in")
            .unique(on: "queue", "called_in", "booked_for")
            .create()
    }

    func revert(on database: any Database) async throws {
        try await database.schema(AppointmentRecord.schema).delete()
    }
}

struct FluentSessionAgenda: SessionAgenda {
    let database: any Database
    var now: @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 }

    func book(ticket: UUID, publicationID: Int, procedure: Procedure) async throws -> Appointment {
        try await sqliteTransaction(on: database) { db in
            try await Self.book(ticket: ticket, publicationID: publicationID, procedure: procedure, at: now(), on: db)
        }
    }

    static func book(ticket: UUID, publicationID: Int, procedure: Procedure,
                     at time: TimeInterval, on db: any Database) async throws -> Appointment {
        guard let queue = procedure.queue else { throw ConsultationError.configuration }
        if let row = try await AppointmentRecord.find(ticket, on: db) {
            guard row.publicationID == publicationID, row.procedure == procedure else {
                throw ConsultationError.invalidSlate
            }
            return try row.appointment()
        }
        guard try await PublishedDecreeRecord.query(on: db).field(\.$id)
            .filter(\.$id == publicationID).first() != nil else { throw ConsultationError.unavailable }
        let tail = try await AppointmentRecord.query(on: db)
            .field(\.$bookedFor).filter(\.$queue == queue).sort(\.$bookedFor, .descending).first()
        let pending = try await AppointmentRecord.query(on: db)
            .filter(\.$queue == queue).filter(\.$calledIn == nil).count()
        let current = Sitting(at: time)
        // The first editorial reservation seals the next ordinary ballot.
        let sealed = try await Self.hasEdition(current.next, on: db)
        let slot = (sealed ? current.next : current).nextAppointment(
            in: queue, pending: pending, after: tail?.bookedFor
        )
        let row = AppointmentRecord()
        row.id = ticket
        row.procedure = procedure
        row.queue = queue
        row.publicationID = publicationID
        row.bookedFor = slot.id
        try await row.create(on: db)
        return try row.appointment()
    }

    static func hasEdition(_ slot: Sitting, on db: any Database) async throws -> Bool {
        try await TopicRecord.query(on: db).field(\.$id).filter(\.$id == slot.id).first() != nil
    }

    private static func firstDue(_ slot: Sitting, on db: any Database) async throws -> AppointmentRecord? {
        guard let queue = slot.procedure.queue else { return nil }
        return try await AppointmentRecord.query(on: db)
            .filter(\.$queue == queue).filter(\.$calledIn == nil)
            .filter(\.$bookedFor <= slot.id).sort(\.$bookedFor).first()
    }

    static func reserved(for slot: Sitting, on db: any Database) async throws -> Bool {
        try await firstDue(slot, on: db) != nil
    }

    func reserved(for slot: Sitting) async throws -> Bool {
        try await Self.reserved(for: slot, on: database)
    }

    func callNext() async throws -> Appointment? {
        try await sqliteTransaction(on: database) { db in
            let time = now()
            let slot = Sitting(at: time)
            guard slot.procedure.queue != nil else { return nil }
            if let called = try await AppointmentRecord.query(on: db)
                .filter(\.$calledIn == slot.id).first() { return try called.appointment() }
            guard let row = try await Self.firstDue(slot, on: db),
                  try await !Self.hasEdition(slot, on: db),
                  try await Self.availableCalls(at: time, on: db) > 0 else { return nil }
            row.calledIn = slot.id
            try await row.update(on: db)
            return try row.appointment()
        }
    }

    func availableCalls() async throws -> Int {
        try await Self.availableCalls(at: now(), on: database)
    }

    // A called matter may be between attempts or leased by another wake.
    // Future bookings and signed orders need no further deliberation.
    static func hasUnsealedHearing(on db: any Database) async throws -> Bool {
        let filing = try await CitizenFilingRecord.query(on: db).field(\.$id)
            .join(AppointmentRecord.self, on: \CitizenFilingRecord.$id == \AppointmentRecord.$id)
            .filter(AppointmentRecord.self, \.$calledIn != nil)
            .filter(\.$closedAt == nil).filter(\.$pending == nil).first()
        if filing != nil { return true }
        return try await MinisterialReviewRecord.query(on: db).field(\.$id)
            .join(AppointmentRecord.self, on: \MinisterialReviewRecord.$id == \AppointmentRecord.$id)
            .filter(AppointmentRecord.self, \.$calledIn != nil)
            .filter(\.$closedAt == nil).filter(\.$pending == nil).first() != nil
    }

    static func availableCalls(at time: TimeInterval, on db: any Database) async throws -> Int {
        let period = BudgetPeriod(Date(timeIntervalSince1970: time))
        var budget = try await ResearchBudgetRecord.find(period.month, on: db)?.ledger ?? ResearchBudget()
        try budget.start(period)
        return budget.availableCalls(in: period)
    }
}
