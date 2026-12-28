import Fluent

extension FluentTopicStore {
    func nationalReserve(before day: Int) async throws -> NationalReserve {
        // Snapshot polls, editions and refinements in three bounded reads.
        // Never load signing keys, participation markers or individual ballots.
        try await sqliteTransaction(on: database) { db in
            let timestamp = now()
            let start = day - NationalReserve.retentionDays
            let polls = try await ConsultationRecord.query(on: db)
                .field(\.$poll).filter(\.$id >= start).filter(\.$id < day)
                .all().map(\.poll)
            guard !polls.isEmpty else { return NationalReserve() }
            let records = try await TopicRecord.query(on: db)
                .field(\.$id).field(\.$edition).filter(\.$id ~~ polls.map(\.day)).all()
            let editions = try Dictionary(uniqueKeysWithValues: records.map { (try $0.requireID(), $0.edition) })
            let register = polls.compactMap { poll in
                editions[poll.day].map { (poll, $0) }
            }
            let jobs = try await RefinementRecord.query(on: db)
                .filter(\.$origin >= start).filter(\.$id < day).all()
            var refinements: [AdmissionRoute: NationalReserve.Refinement] = [:]
            for record in jobs {
                let key = AdmissionRoute.recall(day: record.origin, candidate: record.candidate)
                guard key == record.job.reference else { throw EditorialError.invalidOutput }
                refinements[key] = record.stage == .adopted ? .adopted(record.job) : .unchanged
            }
            return NationalReserve(register, at: timestamp, refinements: refinements)
        }
    }
}
