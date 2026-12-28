import Fluent

extension FluentTopicStore {
    func nationalReserve(before day: Int) async throws -> NationalReserve {
        // Snapshot at most one month of polls and editions in two reads.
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
            return NationalReserve(register, at: timestamp)
        }
    }
}
