import Fluent

struct FluentConsultationCaseReader: ConsultationCaseReader {
    let database: any Database

    func status(for day: Int, at time: Double) async throws -> ConsultationCaseStatus? {
        // Publication and queue removal commit together. Use one snapshot so
        // a concurrent publication cannot leave the report between states.
        try await sqliteTransaction(on: database) { db in
            if let entry = try await PublishedDecreeRecord.query(on: db)
                .field(\.$id).filter(\.$reference == PublishedDecree.reference(for: day)).first() {
                return .published(publicationID: try entry.requireID())
            }
            guard try await ConsultationSchedule.query(on: db)
                .field(\.$id).filter(\.$id == day).first() != nil else { return nil }

            // A lease is sufficient to distinguish active work from a pause.
            // Never load private evidence, planner responses or ownership tokens.
            guard let record = try await InvestigationRecord.query(on: db)
                .field(\.$leaseUntil).filter(\.$id == Investigation.id(forConsultation: day)).first()
            else { return .awaitingReferral }
            return record.leaseUntil > time ? .underExamination : .pending
        }
    }
}
