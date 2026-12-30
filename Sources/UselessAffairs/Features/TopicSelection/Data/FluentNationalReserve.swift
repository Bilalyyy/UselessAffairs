import Fluent

extension FluentTopicStore {
    func nationalReserve(before day: Int) async throws -> NationalReserve {
        // Snapshot polls, editions and refinements in bounded reads.
        // Never load signing keys, participation markers or individual ballots.
        try await sqliteTransaction(on: database) { db in
            let timestamp = now()
            let start = Sitting.day(of: day) - NationalReserve.retentionDays
            let query = ConsultationRecord.query(on: db).field(\.$poll).filter(\.$id < day)
            if Sitting.isSession(day) {
                // Include the daily register during the first month of the transition.
                query.group(.or) { group in
                    group.group(.and) {
                        $0.filter(\.$id >= start).filter(\.$id < Sitting.firstEdition(on: 0))
                    }
                    group.filter(\.$id >= Sitting.firstEdition(on: start))
                }
            } else {
                query.filter(\.$id >= start)
            }
            let polls = try await query.all().map(\.poll)
            guard !polls.isEmpty else { return NationalReserve() }
            var register: [(Consultation, TopicEdition)] = []
            var openDebates: [Int: String] = [:]
            // A month of quarter-hour sittings exceeds SQLite's older bind limit.
            for offset in stride(from: 0, to: polls.count, by: 128) {
                let batch = polls[offset...].prefix(128)
                let records = try await TopicRecord.reusable(on: db)
                    .field(\.$id).field(\.$edition).filter(\.$id ~~ batch.map(\.day)).all()
                let editions = try Dictionary(uniqueKeysWithValues: records.map { (try $0.requireID(), $0.edition) })
                register += batch.compactMap { poll in editions[poll.day].map { (poll, $0) } }
                // Only an explicit public decision can return a winning matter.
                let decrees = try await PublishedDecreeRecord.query(on: db)
                    .field(\.$reference).field(\.$title).field(\.$content)
                    .filter(\.$reference ~~ batch.map { PublishedDecree.reference(for: $0.day) }).all()
                for row in decrees {
                    guard let decree = row.content, decree.position == .open, decree.outcome == .ruling,
                          row.reference == PublishedDecree.reference(for: decree.day) else { continue }
                    openDebates[decree.day] = row.title
                }
            }
            // Refinements use UTC workdays even when their origin is a sitting.
            let lastWorkDay = Sitting.isSession(day) ? Sitting.day(of: day) : day - 1
            let jobs = try await RefinementRecord.query(on: db)
                .filter(\.$origin >= start).filter(\.$id >= start)
                .filter(\.$id <= lastWorkDay).all()
            var refinements: [AdmissionRoute: NationalReserve.Refinement] = [:]
            for record in jobs {
                let key = AdmissionRoute.recall(day: record.origin, candidate: record.candidate)
                guard key == record.job.reference else { throw EditorialError.invalidOutput }
                refinements[key] = record.stage == .adopted ? .adopted(record.job) : .unchanged
            }
            let firstDay = try await Self.inauguralDay(for: polls, on: db)
            return NationalReserve(register, at: timestamp, firstDay: firstDay, ballots: polls,
                                   openDebates: openDebates, refinements: refinements, forEdition: day)
        }
    }

    // The oldest poll in a rolling window need not be the inaugural one.
    // Skip the register lookup once all historical short ballots have aged out.
    static func inauguralDay(for polls: [Consultation], on db: any Database) async throws -> Int? {
        guard polls.contains(where: { $0.options.count == 2 && $0.closes > $0.opens }) else { return nil }
        return try await ConsultationRecord.query(on: db).field(\.$id).sort(\.$id).first()?.id
    }
}
