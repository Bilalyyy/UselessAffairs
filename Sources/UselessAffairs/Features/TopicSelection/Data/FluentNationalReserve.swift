import Fluent

extension FluentTopicStore {
    func nationalReserve(before day: Int) async throws -> NationalReserve {
        // Snapshot polls, editions and refinements in bounded reads.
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
            // Only an explicit public decision can return a winning matter.
            // A pending file or historical withholding never authorizes a rewrite.
            let decrees = try await PublishedDecreeRecord.query(on: db)
                .field(\.$reference).field(\.$title).field(\.$content)
                .filter(\.$reference ~~ polls.map { PublishedDecree.reference(for: $0.day) }).all()
            var openDebates: [Int: String] = [:]
            for row in decrees {
                guard let decree = row.content, decree.position == .open, decree.outcome == .ruling,
                      row.reference == PublishedDecree.reference(for: decree.day) else { continue }
                openDebates[decree.day] = row.title
            }
            let jobs = try await RefinementRecord.query(on: db)
                .filter(\.$origin >= start).filter(\.$id < day).all()
            var refinements: [AdmissionRoute: NationalReserve.Refinement] = [:]
            for record in jobs {
                let key = AdmissionRoute.recall(day: record.origin, candidate: record.candidate)
                guard key == record.job.reference else { throw EditorialError.invalidOutput }
                refinements[key] = record.stage == .adopted ? .adopted(record.job) : .unchanged
            }
            // The first day in a rolling window is not necessarily the first poll.
            // Once the legacy poll ages out, ordinary ballots need no extra read.
            let firstDay: Int?
            if polls.contains(where: { $0.options.count == 2 && $0.closes <= timestamp }) {
                firstDay = try await ConsultationRecord.query(on: db).field(\.$id).sort(\.$id).first()?.id
            } else {
                firstDay = nil
            }
            return NationalReserve(register, at: timestamp, firstDay: firstDay,
                                   openDebates: openDebates, refinements: refinements)
        }
    }
}
