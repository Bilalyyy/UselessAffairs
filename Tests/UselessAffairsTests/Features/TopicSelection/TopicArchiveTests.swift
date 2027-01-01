import Fluent
import FluentSQLiteDriver
import Foundation
import Testing
import VaporTesting
@testable import UselessAffairs

struct TopicArchiveTests {
    private func edition(_ day: Int) -> TopicEdition {
        var value = TopicEdition(day: day)
        value.attempts = 2
        let verdicts: [EditorialVerdict] = [.unsafe, .eligible, .duplicate, .eligible, .unsuitable,
                                           .eligible, .alternate, .eligible]
        for (id, verdict) in verdicts.enumerated() {
            let subject = "proposal\(day)x\(id)"
            value.topics.append(Topic(ballotQuestion: "May \(subject) apply for a recess?"))
            let previous = EditorialPrecedent(day: day - 1, question: "An earlier private question?")
            value.reviews.append(.ranked(id, verdict, reason: "Review of \(subject).",
                                         precedent: verdict == .duplicate ? previous : nil))
        }
        value.shortlist = [5, 1, 3]
        return value
    }

    private func insert(_ value: TopicEdition, busyUntil: Double = 0, on db: any Database) async throws {
        let row = TopicRecord()
        row.id = value.day
        row.edition = value
        row.busyUntil = busyUntil
        row.slate = value.slate
        try await row.create(on: db)
    }

    @Test func legacyProvisionalSlatesAreExcludedBeforeArchiveMaintenance() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let day = 21_000
            let time = Double(day * 86_400)
            let opened = edition(day)
            _ = try await recordBallot(opened, at: time, on: app.db)
            // Earlier versions filled the slate column before opening the poll.
            try await insert(edition(day + 1), on: app.db)
            let store = FluentTopicStore(database: app.db, now: { time })
            let history = try await store.recentHistory(before: day + 2)
            #expect(history.map(\.topic) == opened.slate)
            #expect(try await TopicRecord.find(day + 1, on: app.db) != nil)
        }
    }

    @Test func indexFailureRollsBackOpeningAndRetryIndexesOnlyPublicChoicesOnce() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let original = edition(21_000)
            try await insert(original, on: app.db)
            let sql = try TopicIndex.sql(on: app.db)
            try await sql.raw("""
                CREATE TRIGGER reject_index BEFORE INSERT ON topic_postings
                BEGIN SELECT RAISE(ABORT, 'fixture failure'); END
                """).run()
            let polls = FluentConsultations(database: app.db, now: { 21_000 * 86_400 })
            let policy = try ConsultationPolicy(duration: "60")
            await #expect(throws: SQLiteError.self) {
                try await polls.openToday(day: original.day, policy: policy)
            }
            #expect(try await polls.latestPoll() == nil)
            try await sql.raw("DROP TRIGGER reject_index").run()
            for _ in 0..<2 { _ = try await polls.openToday(day: original.day, policy: policy) }
            let store = FluentTopicStore(database: app.db)
            let matches = try await store.matches(for: original.topics, before: original.day + 100)
            for (topic, match) in zip(original.topics, matches) {
                #expect((match.nearCopy != nil) == original.slate.contains(topic))
            }
        }
    }

    @Test func openingDropsRejectedTextWithoutChangingRankVotesOrTheWinningCase() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let day = 21_000
            let time = Double(day * 86_400 + 30)
            let original = edition(day)
            try await insert(original, on: app.db)
            let polls = FluentConsultations(database: app.db, now: { time })
            let poll = try await polls.openToday(day: day, policy: .init(duration: "60"))
            let store = FluentTopicStore(database: app.db, now: { time })
            let saved = try await store.load(day: day)
            let json = String(decoding: try JSONEncoder().encode(saved), as: UTF8.self)
            for id in [0, 2, 4] {
                #expect(!json.contains("proposal\(day)x\(id)"))
                #expect(saved.topic(for: id) == nil)
            }
            #expect(!json.contains("An earlier private question"))
            #expect(saved.slate == original.slate)
            #expect(saved.shortlist == poll.options.map(\.id))
            #expect(saved.reviews.count == 5)
            let stock = try await store.unseenStock(before: day + 1)
            #expect(stock.entries.map(\.rank) == [7, 6])
            #expect(stock.refinement?.candidate == 6)
            #expect(try await polls.vote(day: day, candidate: 3, marker: "local-voter") == .accepted)
            let counted = try #require(try await polls.latestPoll())
            let winner = try WinningCase(poll: counted, edition: saved, now: poll.closes)
            #expect(winner.seed.question == original.topics[3].question)
            let reserve = try await FluentTopicStore(database: app.db, now: { poll.closes })
                .nationalReserve(before: day + 1)
            #expect(reserve.entries.map(\.id) == [5, 1])
        }
    }

    @Test func legacyReceiptsCanExpireWithoutRefundingTheWinner() throws {
        var value = edition(10)
        value.decisions = [.init(id: 2, source: 0, reason: "Rejected search material")]
        let options = try #require(value.shortlist).map { BallotOption(id: $0, question: value.topics[$0].question) }
        let poll = try Consultation(day: value.day, options: options, now: 0, duration: 60)
        let allowance = value.remainingInvestigationCredits
        #expect(try value.compact(for: poll) == .stock)
        #expect(value.decisions.isEmpty)
        #expect(try value.compact(for: poll, retaining: []) == .finalists)
        #expect(try value.compact(for: poll, retaining: []) == .finalists)
        #expect(value.remainingInvestigationCredits == allowance)
        #expect(value.slate.map(\.question) == options.map(\.question))
    }

    private func recordBallot(_ value: TopicEdition, at time: Double, on db: any Database) async throws -> Consultation {
        try await insert(value, on: db)
        let row = ConsultationRecord()
        row.id = value.day
        let options = try #require(value.shortlist).map { BallotOption(id: $0, question: value.topics[$0].question) }
        row.poll = try Consultation(day: value.day, options: options, now: time, duration: 60)
        row.signingKey = Data()
        try await row.create(on: db)
        let opened = try #require(try await TopicRecord.find(value.day, on: db))
        try await TopicIndex.insert([opened], on: db)
        return row.poll
    }

    @Test func aLegacySelectionChecksForDuplicatesBeyondTheFirstBatch() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let first = 21_000
            let last = first + 70
            for day in first...last {
                _ = try await recordBallot(edition(day), at: Double(day * 86_400), on: app.db)
            }
            var frozen = edition(last + 1)
            frozen.topics[5] = edition(first).topics[5]
            try await insert(frozen, on: app.db)
            let ballots = FluentConsultations(database: app.db, now: { Double((last + 1) * 86_400) })
            await #expect(throws: ConsultationError.invalidSlate) {
                try await ballots.openToday(day: last + 1, policy: .init())
            }
            #expect(try await ballots.latestPoll()?.day == last)
        }
    }

    @Test func onlyTheInauguralPublicBallotKeepsItsAppealsUntilDayThirty() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let first = 21_000
            for day in first...(first + 1) {
                var value = edition(day)
                value.shortlist = [5, 1]
                try await insert(value, on: app.db)
                // Only legacy records can contain a timed two-choice ballot.
                let json = """
                {"day":\(day),"opens":0,"closes":60,"options":[
                 {"id":5,"question":"\(value.topics[5].question)"},
                 {"id":1,"question":"\(value.topics[1].question)"}],
                 "counts":{},"flagged":{},"duplicates":0,"invalid":0,"recent":{}}
                """
                let row = ConsultationRecord()
                row.id = day
                row.poll = try JSONDecoder().decode(Consultation.self, from: Data(json.utf8))
                row.signingKey = Data()
                try await row.create(on: app.db)
            }
            let expiry = Double((first + NationalReserve.retentionDays + 1) * 86_400)
            try await FluentTopicArchive(database: app.db, now: { expiry - 1 }).maintain()
            #expect(try await TopicRecord.find(first, on: app.db)?.edition.topics.count == 8)
            #expect(try await TopicRecord.find(first + 1, on: app.db)?.edition.topics.count == 2)
            try await FluentTopicArchive(database: app.db, now: { expiry }).maintain()
            #expect(try await TopicRecord.find(first, on: app.db)?.edition.topics.count == 2)
        }
    }

    @Test func maintenanceProtectsPendingRevisionsWithoutReopeningRejectedOnes() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let day = 21_000
            let time = Double(day * 86_400)
            let value = edition(day)
            _ = try await recordBallot(value, at: time, on: app.db)
            let store = FluentTopicStore(database: app.db, now: { time })
            let stock = try await store.unseenStock(before: day + 1)
            var job = try #require(stock.refinement)
            job.draft = Topic(ballotQuestion: "Can an adjournment be summoned to appear?")
            let row = RefinementRecord()
            row.id = day
            row.origin = job.origin
            row.candidate = job.candidate
            row.job = job
            row.stage = .drafted
            try await row.create(on: app.db)

            let archive = FluentTopicArchive(database: app.db, now: { time })
            try await archive.maintain()
            let pending = try await store.load(day: day)
            #expect(pending.topic(for: job.candidate) == job.original)
            #expect(try await store.unseenStock(before: day + 1).refinement == nil)

            row.stage = .retained
            try await row.update(on: app.db)
            try await archive.maintain()
            let closed = try await store.load(day: day)
            #expect(closed.topic(for: job.candidate) == nil)
            #expect(closed.topic(for: 7) == value.topics[7])
            #expect(closed.slate == value.slate)
        }
    }

    @Test func stockExpiresByUTCDateEvenWhenNoNewBallotsOpen() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let day = 21_000
            let start = Double(day * 86_400)
            let first = Sitting.firstEdition(on: day)
            // More than twenty votes in one day must not age out the first question.
            for offset in 0..<24 {
                let time = start + Double(offset * 900)
                _ = try await recordBallot(edition(first + offset), at: time, on: app.db)
            }
            let expires = start + Double((UnseenStock.retentionDays + 1) * 86_400)
            let before = FluentTopicArchive(database: app.db, now: { expires - 1 })
            try await before.maintain()
            let records = try await TopicRecord.query(on: app.db).all()
            #expect(records.reduce(0) { $0 + $1.edition.topics.count - 3 } == UnseenStock.capacity)
            let kept = try #require(try await TopicRecord.find(first, on: app.db))
            #expect(kept.edition.topic(for: 7) != nil)
            let store = FluentTopicStore(database: app.db, now: { expires }, schedule: .sessions)
            let cutoff = Sitting(at: expires).id
            #expect(try await store.unseenStock(before: cutoff).entries.isEmpty)
            let archive = FluentTopicArchive(database: app.db, now: { expires })
            for _ in 0..<3 { try await archive.maintain() }
            let after = try await TopicRecord.query(on: app.db).all()
            #expect(after.count == 24)
            #expect(after.allSatisfy { $0.edition.topics.count == 3 && $0.archiveStage == .finalists })
            let reserve = try await store.nationalReserve(before: cutoff)
            #expect(!reserve.available(on: cutoff).isEmpty)
        }
    }

    @Test func aFrozenDrawCanOpenAfterItsSourceExpiresAtUTCMidnight() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let day = 21_000
            var original = edition(day)
            for id in [4, 6] {
                original.reviews[id] = .ranked(id, .eligible, reason: "Ready for the ballot.")
            }
            _ = try await recordBallot(original, at: Double(day * 86_400), on: app.db)
            let midnight = Double((day + UnseenStock.retentionDays + 1) * 86_400)
            let policy = try ConsultationPolicy(schedule: .paris)
            let ballotDay = try policy.schedule.window(at: midnight - 30).day
            let store = FluentTopicStore(database: app.db, now: { midnight - 30 }, schedule: .paris)
            let select = SelectDailyTopics(store: store) { throw ConnectorError.connectorUnavailable }
            let frozen = try await select(day: ballotDay, availableCalls: 0)
            #expect(frozen.isStockBallot)

            try await FluentTopicArchive(database: app.db, now: { midnight + 30 }).maintain()
            #expect(try await TopicRecord.find(day, on: app.db)?.edition.topic(for: 4) == nil)
            let polls = FluentConsultations(database: app.db, now: { midnight + 30 })
            let poll = try await polls.openToday(day: ballotDay, policy: policy)
            #expect(poll.options.map(\.question) == frozen.slate.map(\.question))
            _ = try WinningCase(poll: poll, edition: frozen, now: poll.closes)
        }
    }

    @Test func oldRowsArePrunedInBatchesAndPendingWorkSurvives() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let day = 21_000
            let time = Double(day * 86_400 + 30)
            for offset in 0...(UnseenStock.retentionDays + 1) {
                let poll = try await recordBallot(edition(day + offset), at: time + Double(offset * 86_400), on: app.db)
                if offset == 0 { try await ConsultationSchedule.enqueue(poll, on: app.db) }
            }
            let timestamp = time + Double((UnseenStock.retentionDays + 1) * 86_400)
            try await insert(edition(day - 2), on: app.db)
            try await insert(edition(day - 1), busyUntil: timestamp + 300, on: app.db)
            let future = day + UnseenStock.retentionDays + 2
            try await insert(TopicEdition(day: future), on: app.db)
            let archive = FluentTopicArchive(database: app.db, now: { timestamp })
            try await archive.maintain()
            try await archive.maintain()
            try await archive.maintain()
            #expect(try await TopicRecord.find(day - 2, on: app.db) == nil)
            #expect(try await TopicRecord.find(day - 1, on: app.db)?.edition.topics.count == 8)
            #expect(try await TopicRecord.find(future, on: app.db)?.archiveStage == nil)
            let oldest = try #require(try await TopicRecord.find(day, on: app.db))
            #expect(oldest.archiveStage == .finalists && oldest.edition.topics.count == 3)
            #expect(oldest.slate == edition(day).slate)
            let recent = try #require(try await TopicRecord.find(day + 1, on: app.db))
            #expect(recent.archiveStage == .stock && recent.edition.topic(for: 7) != nil)
            let all = try await TopicRecord.query(on: app.db).filter(\.$id >= day).filter(\.$id < future).all()
            #expect(all.reduce(0) { $0 + $1.edition.topics.count - 3 } == 2 * (UnseenStock.retentionDays + 1))
            let queue = FluentWinningCaseQueue(database: app.db, now: { timestamp })
            let pending = try #require(try await queue.prepareNext())
            #expect(pending.seed.question == edition(day).topics[5].question)
        }
    }
}
