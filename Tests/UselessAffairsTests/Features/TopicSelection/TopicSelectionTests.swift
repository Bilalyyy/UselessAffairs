import Fluent
import Foundation
import Testing
import VaporTesting
@testable import UselessAffairs

struct TopicSelectionTests {
    private let day = 21000

    private struct Desk: EditorialDesk {
        var unavailable = false
        var repeatOne = false
        var reject = false
        var invalidCitation = false
        var rejectFirst = false
        var malformedFirst = false
        var invalidMark = false
        var secondBatchError: ConnectorError?
        var failSecondReview = false

        func propose(_ brief: ProposalBrief) async throws -> [Topic] {
            if unavailable { throw ConnectorError.gatewayStatus(429) }
            if let secondBatchError, !brief.current.isEmpty { throw secondBatchError }
            let labels = ["umbrellas", "socks", "clouds", "doors", "hats", "spoons", "snails", "pigeons"]
            return labels.prefix(brief.count).map { label in
                let word = repeatOne ? "umbrellas" : label
                var proposal = Topic(question: "Can \(word) qualify for honorary \(word) status?", subject: word,
                                     domain: word, method: word, angle: word, query: "history of \(word)")
                if malformedFirst && label == "umbrellas" {
                    proposal.debate = Debate(thesis: "Keep them open.", antithesis: "KEEP THEM OPEN!")
                }
                return proposal
            }
        }

        func review(_ topics: [Topic], precedents: [[String]]) async throws -> [TopicReview] {
            if failSecondReview && precedents.contains(where: { !$0.isEmpty }) {
                throw ConnectorError.invalidToolCall
            }
            return topics.indices.map { id in
                TopicReview(id: id, safe: !reject, duplicate: false,
                            scores: [invalidMark && id == 0 ? 26 : 25, 20, 20, 15, 10, 10], reason: "Admissible")
            }
        }

        func verify(_ edition: TopicEdition, ids: [Int]) async throws -> [EvidenceReview] {
            ids.map { id in
                EvidenceReview(id: id, source: invalidCitation ? 9 : (rejectFirst && id == 0 ? 0 : 1), reason: "Reviewed")
            }
        }
    }

    private struct Search: WebSearch {
        var used = 0
        func quota(timeout: Duration) async throws -> SearchQuota {
            try SearchQuota(limit: 1000, used: used, keyLimit: nil, keyUsed: 0)
        }

        func search(_ query: String, timeout: Duration) async throws -> SearchEvidence {
            SearchEvidence(retrievedAt: Date(), sources: [.init(url: "https://example.org/a", excerpt: query)])
        }
    }

    private func store(_ app: Application, day: Int) -> FluentTopicStore {
        FluentTopicStore(database: app.db, now: { Double(day * 86400) + 60 })
    }

    @Test func oneInvalidArgumentPairDoesNotWasteTheWholeBatch() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let select = SelectDailyTopics(store: store(app, day: day), desk: Desk(malformedFirst: true), search: Search())
            let result = try await select(day: day)
            #expect(result.slate.map(\.subject) == ["socks", "clouds", "doors"])
            #expect(result.attempts == 3)
        }
    }

    @Test func malformedMarkExcludesOnlyItsOwnCandidateAcrossResume() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let select = SelectDailyTopics(store: store(app, day: day), desk: Desk(invalidMark: true), search: Search())
            _ = try await select(day: day, oneStep: true)
            let reviewed = try await select(day: day, oneStep: true)
            #expect(reviewed.reviews.count == TopicEdition.batchSize)
            #expect(reviewed.scores[0] == nil)
            let result = try await select(day: day)
            #expect(result.shortlist == [1, 2, 3])
            #expect(result.attempts == 3)
            #expect(result.checks[0] == nil)
        }
    }

    @Test func creativeMeritBreaksTiesWithoutOverridingHigherScores() {
        func review(_ id: Int, _ marks: [Int]) -> TopicReview {
            TopicReview(id: id, safe: true, duplicate: false, scores: marks, reason: "Reviewed")
        }
        var edition = TopicEdition(day: day)
        // Equal totals can come from different strengths. The provider may reorder rows.
        edition.reviews = [
            review(2, [20, 16, 14, 10, 5, 5]),
            review(0, [20, 10, 10, 15, 8, 7]),
            review(3, [21, 10, 10, 15, 8, 7]),
            review(1, [20, 14, 16, 10, 5, 5])
        ]
        for review in edition.reviews { edition.scores[review.id] = review.scores.reduce(0, +) }
        #expect(edition.ranking == [3, 1, 2, 0])
    }

    @Test func optionalBatchFailureContinuesWithTheFirstBatchInOneRun() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let desk = Desk(repeatOne: true, secondBatchError: .invalidToolCall)
            let select = SelectDailyTopics(store: store(app, day: day), desk: desk, search: Search(), fallbackDesks: [desk])
            let result = try await select(day: day)
            #expect(result.shortlist == [0])
            #expect(result.attempts == 5)
            #expect(result.searchesUsed == 1)
            #expect(result.decisions.first?.source == 1)
            let replay = try await select(day: day)
            #expect(replay.revision == result.revision)
        }
    }

    @Test(arguments: [false, true])
    func singleModelResumesFirstBatchAfterOptionalFailure(duringReview: Bool) async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let store = store(app, day: day)
            let desk = Desk(repeatOne: true, secondBatchError: duringReview ? nil : .invalidToolCall,
                            failSecondReview: duringReview)
            let select = SelectDailyTopics(store: store, desk: desk, search: Search())
            let steps = duringReview ? 4 : 3
            for _ in 0..<steps { _ = try await select(day: day, oneStep: true) }
            let saved = try await store.load(day: day)
            #expect(saved.next == .search(0))
            #expect(saved.searchesUsed == 0)
            let resumed = try await select(day: day)
            #expect(resumed.shortlist == [0])
            #expect(resumed.attempts == steps + 1)
            #expect(resumed.searchesUsed == 1)
        }
    }

    @Test func optionalBatchCannotHideAuthorizationFailure() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let store = store(app, day: day)
            let desk = Desk(repeatOne: true, secondBatchError: .gatewayStatus(403))
            let select = SelectDailyTopics(store: store, desk: desk, search: Search())
            await #expect(throws: ConnectorError.gatewayStatus(403)) { try await select(day: day) }
            let saved = try await store.load(day: day)
            #expect(saved.next == .propose)
            #expect(saved.searchesUsed == 0)
        }
    }

    @Test(arguments: [0, 3])
    func exhaustedModelBudgetAllowsAppealsBeforeSearchOrVerification(paidSearches: Int) async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let store = store(app, day: day)
            let select = SelectDailyTopics(store: store, desk: Desk(), search: Search())
            _ = try await select(day: day, oneStep: true)
            let reviewed = try await select(day: day, oneStep: true)
            for _ in 0..<paidSearches { _ = try await select(day: day, oneStep: true) }
            let ledger = try #require(try await ResearchBudgetRecord.query(on: app.db).first())
            ledger.ledger.modelCallsToday = ResearchBudget.dailyModelCalls
            try await ledger.update(on: app.db)
            let completed = try await select(day: day)
            #expect(completed.shortlist == [0, 1, 2])
            #expect(completed.admissions?.count == 3)
            #expect(completed.attempts == reviewed.attempts)
            #expect(completed.searchesUsed == paidSearches)
            #expect(completed.decisions.isEmpty)
            #expect(try await ResearchBudgetRecord.query(on: app.db).first()?.ledger.searchesToday == paidSearches)
        }
    }

    @Test func modestScoresSurviveAndDiversityDoesNotCreateVacancies() throws {
        var edition = TopicEdition(day: day)
        let labels = [("kiwis", "animals", "award"), ("snails", "Animals", "award"), ("horses", "animals", "award"),
                      ("clocks", "time", "liability"), ("croissants", "food", "jurisdiction")]
        edition.topics = labels.map { subject, domain, angle in
            Topic(question: "Can \(subject) claim \(angle)?", subject: subject, domain: domain,
                  method: "survey", angle: angle, query: "history of \(subject)")
        }
        let policy = EditorialPolicy(day: day, history: [])
        let review = TopicReview(id: 4, safe: true, duplicate: false, scores: [17, 14, 12, 6, 9, 8], reason: "Debatable.")
        #expect(policy.score(edition.topics[4], review: review) == 66)
        edition.scores = [0: 94, 1: 93, 2: 92, 3: 70, 4: 66]
        #expect(edition.eligible == [0, 3, 4])
        #expect(edition.diverse([0, 1, 2]) == [0, 1, 2])
        edition.topics[0].debate = Debate(thesis: "Kiwis deserve a medal.", antithesis: "Medals impede nesting.")
        edition.topics[0].fictionalExhibit = "See https://example.org for proof."
        #expect(throws: EditorialError.invalidOutput) { try edition.topics[0].validate() }
    }

    @Test func editorialFallbackChargesEveryAttemptAndReleasesTheReservation() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let select = SelectDailyTopics(
                store: store(app, day: day), desk: Desk(unavailable: true), search: Search(), fallbackDesks: [Desk()]
            )
            let result = try await select(day: day)
            #expect(result.attempts == 4)
            #expect(result.shortlist == [0, 1, 2])
            #expect(try await ResearchBudgetRecord.query(on: app.db).first()?.ledger.modelCallsToday == 4)
        }
    }

    @Test func resumesRanksTiesAndSkipsPastBallots() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let store = store(app, day: day)
            let select = SelectDailyTopics(store: store, desk: Desk(), search: Search())
            for _ in 0..<3 { _ = try await select(day: day, oneStep: true) }
            let partial = try await store.load(day: day)
            #expect(partial.checks.count == 1)
            let result = try await select(day: day)
            #expect(result.shortlist == [0, 1, 2])
            let replay = try await select(day: day)
            #expect(replay.revision == result.revision)
            let ledger = try await ResearchBudgetRecord.query(on: app.db).first()
            #expect(ledger?.ledger.modelCallsToday == 3)
            #expect(ledger?.ledger.searchesToday == 3)
            let tomorrow = SelectDailyTopics(store: self.store(app, day: day + 1), desk: Desk(), search: Search())
            let next = try await tomorrow(day: day + 1)
            #expect(next.shortlist == [3, 4, 5])
        }
    }

    @Test func repeatedTopicsAndRejectionsNeverFillTheBallotArtificially() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            for (index, desk) in [Desk(repeatOne: true), Desk(reject: true)].enumerated() {
                let select = SelectDailyTopics(store: store(app, day: day + index), desk: desk, search: Search())
                let result = try await select(day: day + index)
                #expect(result.topics.count == 16)
                #expect(result.slate.count == (index == 0 ? 1 : 0))
                #expect(result.checks.count == result.slate.count)
            }
        }
    }

    @Test func exhaustedQuotaStillAllowsReviewOfPaidEvidenceAfterRestart() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let store = store(app, day: day)
            let initial = SelectDailyTopics(store: store, desk: Desk(), search: Search())
            for _ in 0..<3 { _ = try await initial(day: day, oneStep: true) }
            let limited = SelectDailyTopics(store: store, desk: Desk(), search: Search(used: 900))
            let partial = try await limited(day: day, oneStep: true)
            #expect(partial.quotaExhausted)
            let result = try await initial(day: day)
            #expect(result.shortlist == [0, 1, 2])
            #expect(result.admissions?.count == 2)
            #expect(result.admissions?[0] == nil)
            #expect(result.searchesUsed == 1)
            #expect(result.attempts == 3)
        }
    }

    @Test func noSearchQuotaAdmitsReviewedTopicsWithoutClaimingEvidence() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let store = store(app, day: day)
            let limited = SelectDailyTopics(store: store, desk: Desk(), search: Search(used: 900))
            let result = try await limited(day: day)
            #expect(result.admissions?.count == 3)
            #expect(result.checks.isEmpty)
            let partial = try await store.load(day: day)
            #expect(partial.shortlist == [0, 1, 2])
            #expect(partial.searchesUsed == 0)
            #expect(partial.attempts == 2)
        }
    }

    @Test func rejectedEvidencePromotesNextRankedTopic() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let select = SelectDailyTopics(store: store(app, day: day), desk: Desk(rejectFirst: true), search: Search())
            let result = try await select(day: day)
            #expect(result.shortlist == [1, 2, 3])
            #expect(result.checks.count == 4)
        }
    }

    @Test func invalidCitationRetriesOnlyTheReviewAndPreservesSearchReceipts() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let select = SelectDailyTopics(
                store: store(app, day: day), desk: Desk(invalidCitation: true), search: Search(), fallbackDesks: [Desk()]
            )
            let result = try await select(day: day)
            #expect(result.shortlist == [0, 1, 2])
            #expect(result.decisions.map(\.source) == [1, 1, 1])
            let ledger = try await ResearchBudgetRecord.query(on: app.db).first()
            #expect(ledger?.ledger.modelCallsToday == 4)
            #expect(ledger?.ledger.searchesToday == 3)
        }
    }

    @Test func inventedEvidenceCannotEnterBallot() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let select = SelectDailyTopics(store: store(app, day: day), desk: Desk(invalidCitation: true), search: Search())
            await #expect(throws: EditorialError.invalidOutput) { try await select(day: day) }
            let record = try await TopicRecord.find(day, on: app.db)
            #expect(record?.edition.shortlist == nil)
        }
    }

    @Test func staleWorkersCannotSpendTwiceOrOverwriteTheCurrentRun() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let store = store(app, day: day)
            let seed = TopicEdition(day: day)
            let first = try await store.reserve(seed, search: nil, quota: nil)
            await #expect(throws: EditorialError.busy) { try await store.reserve(seed, search: nil, quota: nil) }
            let later = FluentTopicStore(database: app.db, now: { Double(day * 86400 + 300) })
            let resumed = try await later.load(day: day)
            _ = try await later.reserve(resumed, search: nil, quota: nil)
            await #expect(throws: EditorialError.staleEdition) { try await store.save(first) }
        }
    }

    @Test func scoringRejectsMalformedAndSemanticDuplicates() async throws {
        let topic = try await Desk().propose(.init(day: day))[0]
        let policy = EditorialPolicy(day: day, history: [])
        let bad = TopicReview(id: 0, safe: true, duplicate: false, scores: [26, 20, 20, 15, 10, 10], reason: "Bad")
        #expect(throws: EditorialError.invalidOutput) { try bad.validate() }
        let duplicate = TopicReview(id: 0, safe: true, duplicate: true, scores: [25, 20, 20, 15, 10, 10], reason: "Seen")
        #expect(policy.score(topic, review: duplicate) == nil)
        #expect(Topic.key(" L’été, À Paris? ") == Topic.key("l ete a paris"))
    }
}

extension TopicSelectionTests {
    @Test func unknownOutcomeIsChargedAndAnotherCandidateIsChecked() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let store = store(app, day: day)
            let start = SelectDailyTopics(store: store, desk: Desk(), search: Search())
            _ = try await start(day: day, oneStep: true)
            let edition = try await start(day: day, oneStep: true)
            let quota = try await Search().quota(timeout: .seconds(1))
            _ = try await store.reserve(edition, search: 0, quota: quota)
            let later = FluentTopicStore(database: app.db, now: { Double(day * 86400 + 300) })
            let resume = SelectDailyTopics(store: later, desk: Desk(), search: Search())
            let result = try await resume(day: day)
            #expect(result.shortlist == [1, 2, 3])
            #expect(result.checks[0] == nil)
            #expect(result.remainingInvestigationCredits == 21)
            let ledger = try await ResearchBudgetRecord.query(on: app.db).first()
            #expect(ledger?.ledger.searchesToday == 4)
        }
    }

    @Test func noCreditIsSpentWithoutAReviewCall() async throws {
        var edition = TopicEdition(day: day)
        edition.topics = try await Desk().propose(.init(day: day))
        edition.reviews = try await Desk().review(edition.topics, precedents: [])
        edition.scores = [0: 95, 1: 92, 2: 90]
        edition.attempts = TopicEdition.modelLimit
        guard case .finalize = edition.next else { Issue.record("Expected a closed desk"); return }
    }

    @Test func penaltiesExpireAndOnlyApplyOncePerDimension() async throws {
        let candidate = try await Desk().propose(.init(day: day))[0]
        let previous = Topic(question: "How many days may a misplaced object remain unclaimed?",
                             subject: "lost property", domain: candidate.domain, method: candidate.method,
                             angle: candidate.angle, query: "unclaimed objects")
        let review = TopicReview(id: 0, safe: true, duplicate: false, scores: [25, 20, 20, 15, 10, 10], reason: "OK")
        let archive = [1, 2].map { ArchivedTopic(day: day - $0, topic: previous) }
        #expect(EditorialPolicy(day: day, history: archive).score(candidate, review: review) == 82)
        #expect(EditorialPolicy(day: day + 30, history: archive).score(candidate, review: review) == 100)
    }
}
