import Fluent

extension FluentTopicStore {
    static func recentPolls(before day: Int, on database: any Database) async throws -> [Consultation] {
        // Only opened editions contribute or consume stock. Missed sittings
        // cannot age it out. Read only poll data, never voter or signing data.
        try await ConsultationRecord.query(on: database).field(\.$poll)
            .filter(\.$id < day).sort(\.$id, .descending).limit(UnseenStock.editionWindow).all().map(\.poll)
    }

    func unseenStock(before day: Int, history: [ArchivedTopic]) async throws -> UnseenStock {
        let polls = try await Self.recentPolls(before: day, on: database)
        guard !polls.isEmpty else { return UnseenStock(editions: [], history: []) }
        let days = polls.map(\.day)
        let records = try await TopicRecord.query(on: database).field(\.$id).field(\.$edition)
            .filter(\.$id ~~ days).all()
        let byDay = try Dictionary(uniqueKeysWithValues: records.map { (try $0.requireID(), $0.edition) })
        let editions = polls.compactMap { poll -> TopicEdition? in
            guard let edition = byDay[poll.day], edition.day == poll.day,
                  edition.shortlist == poll.options.map(\.id) else { return nil }
            return edition
        }
        let jobs = try await RefinementRecord.query(on: database).filter(\.$origin ~~ days).all()
        var decisions: [CandidateReference: NationalReserve.Refinement] = [:]
        for record in jobs {
            let key = CandidateReference(day: record.origin, candidate: record.candidate)
            guard key.day == record.job.origin, key.candidate == record.job.candidate else {
                throw EditorialError.invalidOutput
            }
            decisions[key] = record.stage == .adopted ? .adopted(record.job) : .unchanged
        }
        return UnseenStock(editions: editions, history: history, decisions: decisions)
    }
}
