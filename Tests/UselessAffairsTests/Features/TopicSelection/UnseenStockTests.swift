import Fluent
import Foundation
import Testing
import VaporTesting
@testable import UselessAffairs

struct UnseenStockTests {
    private func batch(_ day: Int, statuses: [EditorialVerdict] = Array(repeating: .eligible, count: 5)) -> TopicEdition {
        var edition = TopicEdition(day: day)
        for verdict in [.eligible, .eligible, .eligible] + statuses {
            let id = edition.topics.count
            edition.topics.append(Topic(ballotQuestion: "May specimen\(day)x\(id) retire from office?"))
            edition.reviews.append(.ranked(id, verdict, reason: "Specify the term of office."))
        }
        edition.shortlist = [0, 1, 2]
        edition.attempts = 2
        return edition
    }

    @Test func keepsTwentyDistinctUnheardQuestionsByEligibilityRankAndSeniority() {
        let batches = (1...6).map { batch($0) }
        let stock = UnseenStock(editions: batches.reversed(), history: [])
        #expect(stock.entries.count == 20)
        #expect(Set(stock.entries.map(\.origin)).count == 20)
        #expect(stock.entries.allSatisfy { $0.origin.candidate >= 3 })
        #expect(stock.entries.prefix(6).map(\.origin.day) == Array(1...6))
        #expect(stock.entries.last?.origin.candidate == 6)
        #expect(stock.refinement == nil)
    }

    @Test func vetoesCopiesAndFoundingMotionsNeverEnterEitherQueue() {
        let first = batch(1, statuses: [.unsafe, .duplicate, .unsuitable, .alternate, .eligible])
        var second = batch(2)
        second.topics[3] = first.topics[7]
        second.topics[4] = FoundingCommission.catalogue[0]
        second.topics[5] = first.topics[0]
        second.topics[6] = Topic(ballotQuestion: "Invalid")
        second.reviews[7] = .ranked(7, .eligible, reason: "")
        let history = first.slate.map { ArchivedTopic(day: 1, topic: $0) }
        let stock = UnseenStock(editions: [first, second], history: history)
        #expect(stock.entries.map(\.topic) == [first.topics[7], first.topics[6]])
        #expect(stock.refinement?.original == first.topics[6])
        var next = TopicEdition(day: 3)
        stock.seed(&next)
        #expect(next.topics == [first.topics[7]])
        #expect(next.next == .propose)
        #expect(next.shortlist == nil)
    }

    @Test func anAlternateRequiresAnApprovedRevisionAndCannotReturnAfterUse() throws {
        let original = batch(1, statuses: [.alternate, .eligible, .eligible])
        let initial = UnseenStock(editions: [original], history: [])
        var job = try #require(initial.refinement)
        let key = CandidateReference(day: 1, candidate: 3)
        let draft = Topic(ballotQuestion: "May the term of office expire during the inaugural speech?")
        job.draft = draft
        job.record(.init(preferred: .second, reason: "Clearer."), draftFirst: true)
        for decision in [NationalReserve.Refinement.unchanged, .adopted(job)] {
            let rejected = UnseenStock(editions: [original], history: [], decisions: [key: decision])
            #expect(rejected.refinement == nil)
            #expect(rejected.entries.count == 2)
        }
        job.record(.init(preferred: .first, reason: "Clearer."), draftFirst: true)
        let approved = UnseenStock(editions: [original], history: [], decisions: [key: .adopted(job)])
        var next = TopicEdition(day: 2)
        approved.seed(&next)
        #expect(next.isStockBallot)
        #expect(next.slate.first == draft)
        #expect(UnseenStock(editions: [original, next], history: [], decisions: [key: .adopted(job)]).entries.isEmpty)
        next.stockOrigins = [key, key, key]
        #expect(!next.isStockBallot)
    }

    private struct Desk: EditorialDesk {
        let day: Int

        func propose(count: Int) async throws -> [Topic] {
            #expect(count == 8)
            return (0..<count).map { Topic(ballotQuestion: "May chair \(day)-\($0) stand for election?") }
        }

        func review(_ topics: [Topic], precedents: [[EditorialPrecedent]]) async throws -> [TopicReview] {
            #expect(topics.count == 8)
            return topics.indices.map { .ranked($0, .eligible, reason: "Ready.") }
        }
    }

    @Test func openingAnOlderDrawInvalidatesAnOverlappingStockSelection() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let policy = try ConsultationPolicy(duration: "60")
            for day in 21_000...21_002 {
                let time = Double(day * 86_400 + 120)
                let store = FluentTopicStore(database: app.db, now: { time })
                let edition = try await SelectDailyTopics(store: store, desk: Desk(day: day))(day: day)
                if day == 21_000 {
                    _ = try await FluentConsultations(database: app.db, now: { time }).openToday(day: day, policy: policy)
                } else {
                    #expect(edition.isStockBallot)
                }
            }
            let time = Double(21_002 * 86_400 + 120)
            let manual = FluentConsultations(database: app.db, now: { time })
            _ = try await manual.open(day: 21_001, policy: policy)
            let later = FluentConsultations(database: app.db, now: { time + 120 })
            await #expect(throws: ConsultationError.invalidSlate) {
                try await later.openToday(day: 21_002, policy: policy)
            }
            #expect(try await ConsultationRecord.query(on: app.db).count() == 2)
        }
    }

    @Test func partialDrawSurvivesRestartAndOnlyAnOpenedBallotConsumesIt() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let policy = try ConsultationPolicy(duration: "60")
            var published = Set<String>()
            for day in 21_000...21_003 {
                let time = Double(day * 86_400 + 120)
                let store = FluentTopicStore(database: app.db, now: { time })
                let polls = FluentConsultations(database: app.db, now: { time })
                let select = SelectDailyTopics(store: store, desk: Desk(day: day))
                let first = try await select(day: day, oneStep: true)
                if day == 21_001 {
                    #expect(first.isStockBallot)
                    let record = try #require(try await TopicRecord.find(day, on: app.db))
                    #expect(record.slate.isEmpty)
                    continue // Missed the opening window.
                }
                if day == 21_002 {
                    let missed = try await store.load(day: day - 1)
                    #expect(first.stockOrigins == missed.stockOrigins)
                    #expect(first.attempts == 0)
                }
                if day == 21_003 {
                    #expect(first.stockCount == 2 && first.next == .review)
                    #expect(first.reviews.count == 2 && first.attempts == 1)
                }
                let resumed = SelectDailyTopics(store: store, desk: Desk(day: day))
                let sealed = try await resumed(day: day)
                #expect(sealed.stockOrigins == first.stockOrigins)
                #expect(sealed.attempts == (day == 21_002 ? 0 : 2))
                let poll = try await polls.openToday(day: day, policy: policy)
                #expect(poll.options.count == 3)
                for option in poll.options {
                    #expect(published.insert(option.question).inserted)
                    #expect(option.admission == nil)
                }
                _ = try WinningCase(poll: poll, edition: sealed, now: poll.closes)
            }
            #expect(published.count == 9)
        }
    }
}
