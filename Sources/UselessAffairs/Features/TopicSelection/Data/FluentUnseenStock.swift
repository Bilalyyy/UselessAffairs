import Fluent
import Foundation

extension FluentTopicStore {
    // Daily IDs and quarter-hour IDs have disjoint ranges. Filter both by
    // calendar date so a quiet week and a busy afternoon age stock equally.
    static func recentPolls(before day: Int, at time: TimeInterval, on db: any Database) async throws -> [Consultation] {
        let earliest = Int(time / 86_400) - UnseenStock.retentionDays
        return try await ConsultationRecord.query(on: db).field(\.$poll)
            .filter(\.$id < day)
            .group(.or) { group in
                group.group(.and) {
                    $0.filter(\.$id >= earliest).filter(\.$id < Sitting.firstEdition(on: 0))
                }
                group.filter(\.$id >= Sitting.firstEdition(on: earliest))
            }
            .sort(\.$id, .descending).all().map(\.poll)
    }

    func unseenStock(before day: Int, history: [ArchivedTopic]) async throws -> UnseenStock {
        let polls = try await Self.recentPolls(before: day, at: now(), on: database)
        guard !polls.isEmpty else { return UnseenStock(editions: [], history: []) }
        let days = polls.map(\.day)
        let records = try await TopicRecord.reusable(on: database).field(\.$id).field(\.$edition)
            .filter(\.$id ~~ days).all()
        let jobs = try await RefinementRecord.query(on: database).filter(\.$origin ~~ days).all()
        return try Self.stock(polls: polls, records: records, jobs: jobs, history: history)
    }

    static func stock(polls: [Consultation], records: [TopicRecord], jobs: [RefinementRecord],
                      history: [ArchivedTopic]) throws -> UnseenStock {
        let byDay = try Dictionary(uniqueKeysWithValues: records.map { (try $0.requireID(), $0.edition) })
        let editions = polls.compactMap { poll -> TopicEdition? in
            guard let edition = byDay[poll.day], edition.day == poll.day,
                  edition.shortlist == poll.options.map(\.id) else { return nil }
            return edition
        }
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
