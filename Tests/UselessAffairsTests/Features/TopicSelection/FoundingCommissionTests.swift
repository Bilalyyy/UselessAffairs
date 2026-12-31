import Fluent
import Foundation
import Testing
import VaporTesting
@testable import UselessAffairs

struct FoundingCommissionTests {
    private struct Desk: EditorialDesk {
        let expectedCount: Int
        var day = 21_000
        var ordinary = true
        var vetoFirst = false
        var imitateCommission = false

        func propose(count: Int) async throws -> [Topic] {
            #expect(count == expectedCount && count > 0)
            if imitateCommission {
                // Include both a forged attribution and a verbatim copy with
                // no attribution. Neither is an autonomous nomination.
                var copy = FoundingCommission.catalogue[0]
                copy.foundingReference = nil
                return [copy] + FoundingCommission.catalogue.prefix(count - 1)
            }
            return (0..<count).map { id in
                let name = "object-\(day)-\(id)"
                return Topic(ballotQuestion: "Can \(name) occupy zone \(id)-\(day) indefinitely?")
            }
        }

        func review(_ topics: [Topic], precedents: [[EditorialPrecedent]]) async throws -> [TopicReview] {
            #expect(topics.count == 8)
            let order = topics.indices.filter { topics[$0].foundingReference == nil }
                + topics.indices.filter { topics[$0].foundingReference != nil }
            return order.map { id in
                let status: EditorialVerdict = ordinary ? .eligible : .alternate
                return .ranked(id, vetoFirst && id == 0 ? .unsafe : status, reason: "Reviewed")
            }
        }
    }

    @Test func changingTenseDoesNotMakeAFoundingMotionNew() {
        let motion = FoundingCommission.catalogue[2]
        let paraphrase = Topic(
            question: "Does an automatic door commit a service error if it opens for someone merely passing by?",
            subject: "entry", domain: "access", method: "observation", angle: "error", query: "sensor activation"
        )
        #expect(paraphrase.isNearDuplicate(of: motion))
        #expect(!paraphrase.isNearDuplicate(of: FoundingCommission.catalogue[1]))
    }

    @Test func foundingMotionsAreDistinctCompleteAndFinite() throws {
        let catalogue = FoundingCommission.catalogue
        #expect(catalogue.compactMap(\.foundingReference) == Array(1...12))
        #expect(Set(catalogue.map(\.question)).count == 12)
        for topic in catalogue {
            try topic.validate()
            #expect(topic.debate == nil && topic.ballotOnly == true)
        }
        let previous = catalogue.map { ArchivedTopic(day: 1, topic: $0) }
        #expect(try FoundingCommission().nominations(seats: 3, history: previous).isEmpty)
    }

    @Test func handoverSurvivesRestartsAndOnlyOpenedBallotsAdvanceIt() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            var appeared = Set<Int>()
            for (offset, seats) in [3, 2, 1, 0, 0].enumerated() {
                let day = 21_000 + offset
                let time = Double(day * 86_400 + 60)
                let store = FluentTopicStore(database: app.db, now: { time })
                let ballots = FluentConsultations(database: app.db, now: { time })
                let desk = Desk(expectedCount: seats == 3 ? 0 : 8 - seats, day: day, vetoFirst: offset == 0)
                let select = SelectDailyTopics(store: store, desk: desk, commission: FoundingCommission())
                let first = try await select(day: day, oneStep: true)
                #expect(first.foundingSeats == seats)
                #expect(first.attempts == (seats == 0 ? 0 : 1))
                if seats == 1 || seats == 2 {
                    let questions = first.topics.map(\.question)
                    #expect(questions == questions.sorted())
                }
                if seats == 0 {
                    #expect(first.isStockBallot)
                } else {
                    #expect(first.reviews.count == (offset == 0 ? 8 : 0))
                }
                let resumed = SelectDailyTopics(store: store, desk: desk, commission: FoundingCommission())
                let edition = try await resumed(day: day)
                #expect(edition.topics == first.topics)
                #expect(edition.slate.count == 3)
                #expect(edition.attempts == [1, 2, 2, 0, 0][offset])
                #expect(edition.searchesUsed == 0)
                #expect(try await resumed(day: day).revision == edition.revision)
                #expect(try await store.foundingSeats(before: day + 1) == seats)
                if offset == 0 { #expect(edition.checks[0] == nil) }
                if seats < 3 { #expect(edition.slate.first?.foundingReference == nil) }
                let poll = try await ballots.openToday(day: day, policy: .init(duration: "60"))
                let references = poll.options.compactMap(\.foundingReference)
                #expect(references.count == seats)
                #expect(appeared.isDisjoint(with: references))
                appeared.formUnion(references)
                let view = ConsultationViewModel(poll: poll, now: time, token: nil, voted: false, archive: .empty)
                #expect(view.options.compactMap(\.admission).filter { $0.contains("Founding Commission") }.count == seats)
                #expect(try await store.foundingSeats(before: day + 1) == max(0, seats - 1))
                let winner = try WinningCase(poll: poll, edition: edition, now: poll.closes)
                #expect(winner.seed.question == edition.slate.first?.question)
                let ledger = try #require(try await ResearchBudgetRecord.query(on: app.db).sort(\.$id, .descending).first())
                var budget = ledger.ledger
                try budget.start(BudgetPeriod(Date(timeIntervalSince1970: time)))
                let spent = budget.modelCallsToday
                #expect(spent == edition.attempts)
                #expect(ledger.ledger.searchesToday == 0)
            }
        }
    }

    @Test func generatedCopiesAndForgedAttributionsNeverReachReview() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let day = 21_000
            let store = FluentTopicStore(database: app.db, now: { Double(day * 86_400 + 60) })
            let desk = Desk(expectedCount: 8, imitateCommission: true)
            let select = SelectDailyTopics(store: store, desk: desk)
            await #expect(throws: EditorialError.invalidOutput) { try await select(day: day) }
            let saved = try await store.load(day: day)
            #expect(saved.topics.isEmpty)
            #expect(saved.attempts == 1)
            #expect(saved.searchesUsed == 0)
        }
    }

    @Test func aPreCommissionBallotKeepsItsDeadlineAndStartsTheHandoverNextDay() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let day = 21_000
            let time = Double(day * 86_400 + 60)
            let store = FluentTopicStore(database: app.db, now: { time })
            let ballots = FluentConsultations(database: app.db, now: { time })
            let old = SelectDailyTopics(store: store, desk: Desk(expectedCount: 8))
            let previous = try await old(day: day)
            let poll = try await ballots.openToday(day: day, policy: .init())
            let current = SelectDailyTopics(store: store, desk: Desk(expectedCount: 0), commission: FoundingCommission())
            let frozen = try await current(day: day)
            #expect(frozen.revision == previous.revision)
            #expect(frozen.foundingSeats == nil)
            #expect(try await store.foundingSeats(before: day + 1) == 3)
            let reopened = try await ballots.openToday(day: day, policy: .init(duration: "60"))
            #expect(reopened.options == poll.options)
            #expect(reopened.closes == poll.closes)
        }
    }

    @Test func appealCanFillVacanciesWithoutCertifyingTheHandover() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let day = 21_000
            let time = Double(day * 86_400 + 60)
            let store = FluentTopicStore(database: app.db, now: { time })
            let select = SelectDailyTopics(store: store, desk: Desk(expectedCount: 0, ordinary: false), commission: FoundingCommission())
            let edition = try await select(day: day)
            #expect(edition.slate.count == 3)
            #expect(edition.admissions?.count == 3)
            let poll = try await FluentConsultations(database: app.db, now: { time }).openToday(day: day, policy: .init())
            let view = ConsultationViewModel(poll: poll, now: time, token: nil, voted: false, archive: .empty)
            #expect(view.appeals == 3 && view.recalls == 0)
            #expect(view.options.allSatisfy { $0.admission?.contains("Founding Commission") == true })
            #expect(try await store.foundingSeats(before: day + 1) == 3)
        }
    }
}

extension FoundingCommissionTests {
    @Test func foundingBallotFitsThreeRemainingCallsAndSurvivesTheUTCReset() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let start = try Date("2026-12-28T14:00:00Z", strategy: .iso8601).timeIntervalSince1970
            let reset = try Date("2026-12-29T00:00:00Z", strategy: .iso8601).timeIntervalSince1970
            let day = Int(reset / 86_400)
            let budget = ResearchBudgetRecord()
            budget.id = 202612
            budget.ledger = ResearchBudget(day: 28, available: 861, searchesToday: 25, modelCallsToday: ResearchBudget.dailyModelCalls - 3)
            try await budget.create(on: app.db)

            func select(at time: Double) -> SelectDailyTopics {
                SelectDailyTopics(
                    store: FluentTopicStore(database: app.db, now: { time }, schedule: .paris),
                    desk: Desk(expectedCount: 0), commission: FoundingCommission()
                )
            }
            let edition = try await select(at: start)(day: day)
            #expect(edition.slate.count == 3)
            #expect(edition.attempts == 1)
            #expect(edition.searchesUsed == 0)
            #expect(edition.slate.allSatisfy { $0.foundingReference != nil })
            let spent = try #require(try await ResearchBudgetRecord.find(202612, on: app.db)?.ledger)
            #expect(spent.day == 28 && spent.modelCallsToday == ResearchBudget.dailyModelCalls - 2 && spent.searchesToday == 25)
            let resumed = try await select(at: reset)(day: day)
            #expect(resumed.revision == edition.revision)
            #expect(try await ResearchBudgetRecord.find(202612, on: app.db)?.ledger.modelCallsToday == ResearchBudget.dailyModelCalls - 2)
        }
    }
}
