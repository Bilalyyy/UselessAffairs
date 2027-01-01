import Fluent
import Foundation
import Testing
import VaporTesting
@testable import UselessAffairs

struct TopicSelectionTests {
    private let day = 21000

    @Test func aManualOpeningInvalidatesAConflictingFreshShortlist() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let policy = try ConsultationPolicy(duration: "60")
            let first = try await SelectDailyTopics(store: store(app, day: day), desk: Desk())(day: day)
            let second = try await SelectDailyTopics(store: store(app, day: day + 1), desk: Desk())(day: day + 1)
            try #require(first.slate == second.slate)
            let time = Double((day + 1) * 86_400 + 120)
            let manual = FluentConsultations(database: app.db, now: { time })
            _ = try await manual.open(day: day, policy: policy)
            let scheduled = FluentConsultations(database: app.db, now: { time + 120 })
            await #expect(throws: ConsultationError.invalidSlate) {
                try await scheduled.openToday(day: day + 1, policy: policy)
            }
            #expect(try await scheduled.latestPoll()?.day == day)
            #expect(try await ConsultationSchedule.find(day + 1, on: app.db) == nil)
            #expect(try await TopicRecord.find(day + 1, on: app.db)?.slate.isEmpty == true)
        }
    }

    private actor Supplement {
        let result: Result<[Topic], ConnectorError>
        var first = true

        init(_ result: Result<[Topic], ConnectorError>) { self.result = result }

        func next() throws -> [Topic]? {
            if first { first = false; return nil }
            return try result.get()
        }
    }

    private struct Desk: EditorialDesk {
        var unavailable = false
        var repeatOne = false
        var reject = false
        var repeatID = false
        var malformedFirst = false
        var invalidReason = false
        var limit = TopicEdition.batchSize
        var supplement: Supplement?
        var failSecondReview = false
        var previousDispute: String?

        func propose(count: Int) async throws -> [Topic] {
            if unavailable { throw ConnectorError.gatewayStatus(429) }
            if let supplement, let batch = try await supplement.next() { return batch }
            let labels = ["umbrellas", "socks", "clouds", "doors", "hats", "spoons", "snails", "pigeons"]
            return labels.prefix(min(limit, count)).map { label in
                let word = repeatOne ? "umbrellas" : label
                let question = malformedFirst && label == "umbrellas" ? "??" : "Can \(word) qualify for honorary \(word) status?"
                return Topic(ballotQuestion: question)
            }
        }

        func review(_ topics: [Topic], precedents: [[EditorialPrecedent]]) async throws -> [TopicReview] {
            if failSecondReview && precedents.contains(where: { !$0.isEmpty }) {
                throw ConnectorError.invalidToolCall
            }
            return topics.indices.map { id in
                if id == 0, let previousDispute, let match = precedents[id].first(where: { $0.question == previousDispute }) {
                    return .ranked(id, .duplicate, reason: "The same dispute was already heard.", precedent: match)
                }
                return .ranked(repeatID ? 0 : id, reject ? .unsafe : .eligible,
                        reason: invalidReason && id == 0 ? "" : "Admissible")
            }
        }
    }

    private func store(_ app: Application, day: Int) -> FluentTopicStore {
        FluentTopicStore(database: app.db, now: { Double(day * 86400) + 60 })
    }

    @Test func ballotQuestionsMustStandAloneAndContainNoLinksOrContactDetails() throws {
        for text in ["Does this need a ruling", "Really??", "Should someone visit www.example.org?",
                     "Should the clerk email someone@example.org?", "May the\nfile be closed?"] {
            #expect(throws: EditorialError.invalidOutput) { try Topic(ballotQuestion: text).validate() }
        }
        let question = "May a library stay open for a reader to finish a sentence?"
        let candidate = Topic(ballotQuestion: question)
        try candidate.validate()
        #expect(candidate.question == question)
        #expect(!candidate.subject.contains("?"))
        #expect(candidate.query.isEmpty && candidate.debate == nil)
    }

    @Test(arguments: [3, 5, 7])
    func shortBatchesResumeAtReviewWithoutPayingForAnotherGeneration(size: Int) async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let store = store(app, day: day)
            let select = SelectDailyTopics(store: store, desk: Desk(limit: size))
            let first = try await select(day: day, oneStep: true)
            #expect(first.topics.count == size)
            #expect(first.next == .review)
            let resumed = SelectDailyTopics(store: store, desk: Desk(unavailable: true))
            let result = try await resumed(day: day)
            #expect(result.reviews.count == size)
            #expect(result.shortlist == [0, 1, 2])
            #expect(result.attempts == 2 && result.searchesUsed == 0)
        }
    }

    @Test func tooFewValidQuestionsRetryBeforeReview() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let select = SelectDailyTopics(store: store(app, day: day), desk: Desk(malformedFirst: true, limit: 3),
                                           fallbackDesks: [Desk(limit: 4)])
            let result = try await select(day: day)
            #expect(result.attempts == 3)
            #expect(result.topics.count == 4 && result.reviews.count == 4)
            #expect(result.shortlist == [0, 1, 2])
        }
    }

    @Test func aMissedSittingLeavesFreshQuestionsEligibleUntilAnActualOpening() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let start = Double(day * 86_400 + 3600)
            let slot = Sitting(at: start).next
            let policy = try ConsultationPolicy(schedule: .sessions)
            let store = FluentTopicStore(database: app.db, now: { start }, schedule: .sessions)
            let missed = try await SelectDailyTopics(store: store, desk: Desk(limit: 3))(day: slot.id)
            #expect(missed.slate.count == 3)
            #expect(try await store.load(day: slot.id).slate == missed.slate)
            let record = try #require(try await TopicRecord.find(slot.id, on: app.db))
            #expect(record.slate.isEmpty)

            let next = FluentTopicStore(database: app.db, now: { slot.start }, schedule: .sessions)
            let ballots = FluentConsultations(database: app.db, now: { slot.start })
            await #expect(throws: EditorialError.staleEdition) {
                try await ballots.openToday(day: slot.id, policy: policy)
            }
            #expect(try await next.recentHistory(before: slot.next.id).isEmpty)
            let fresh = try await SelectDailyTopics(store: next, desk: Desk(limit: 3))(day: slot.next.id)
            #expect(fresh.slate == missed.slate)
            #expect(fresh.attempts == 2)
            _ = try await ballots.openToday(day: slot.next.id, policy: policy)
            let history = try await next.recentHistory(before: slot.next.id + 1)
            #expect(history.map(\.topic) == missed.slate)
            #expect(history.allSatisfy { $0.day == slot.next.id })
            let budget = try #require(try await ResearchBudgetRecord.query(on: app.db).first()?.ledger)
            #expect(budget.modelCallsToday == missed.attempts + fresh.attempts)
        }
    }

    @Test func readerCanVetoAParaphraseAndOneNewQuestionCanFillTheVacancy() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let earlier = Topic(ballotQuestion: "Are umbrellas entitled to honorary recognition?")
            let previous = store(app, day: day - 1)
            var edition = try await previous.reserve(TopicEdition(day: day - 1))
            edition.topics = [earlier]
            edition.reviews = [.ranked(0, .eligible, reason: "Admissible")]
            edition.shortlist = [0]
            _ = try await previous.save(edition)
            let ballots = FluentConsultations(database: app.db, now: previous.now)
            _ = try await ballots.openToday(day: day - 1, policy: .init(enabled: "false"))

            let extra = Topic(ballotQuestion: "May a lift decline a single flight of stairs?")
            let desk = Desk(limit: 3, supplement: Supplement(.success([extra])), previousDispute: earlier.question)
            let result = try await SelectDailyTopics(store: store(app, day: day), desk: desk)(day: day)
            let first = try #require(result.topics.first)
            #expect(!first.isNearDuplicate(of: earlier))
            #expect(result.reviews.first?.verdict == .duplicate)
            #expect(result.reviews.first?.precedent == EditorialPrecedent(day: day - 1, question: earlier.question))
            #expect(result.shortlist == [1, 2, 3])
            #expect(result.slate.last == extra)
            #expect(result.attempts == 4 && result.searchesUsed == 0)
        }
    }

    @Test func aSharedSettingOrInventedCaseCannotDisqualifyAQuestion() throws {
        let earlier = [
            "Can a traffic cone reserve a parking space if left unattended overnight?",
            "Must a public bench change its orientation when the sun reaches its highest point?"
        ]
        let archive = earlier.map { ArchivedTopic(day: day - 1, topic: Topic(ballotQuestion: $0)) }
        let questions = [
            "May a cat sit in a chair reserved for humans at a municipal bench?",
            "Should a forgotten hat left on a park bench be considered lost property after ten minutes?"
        ]
        for (id, question) in questions.enumerated() {
            let topic = Topic(ballotQuestion: question)
            let matches = EditorialMatches(for: topic, in: archive)
            #expect(matches.references.isEmpty)
            let claim = TopicReview.ranked(id, .duplicate, reason: "Repeated issue.",
                                          precedent: .init(day: day - 1, question: earlier[id]))
            let resolved = try matches.resolve(claim, id: id)
            #expect(resolved.verdict == .alternate && resolved.precedent == nil)
            #expect(!resolved.duplicate)
        }
    }

    @Test func exactPrecedentOutranksAMoreRecentNearCopy() throws {
        let original = Topic(ballotQuestion: "May a lost library card receive a certificate of absence?")
        let variant = Topic(ballotQuestion: "May a lost library card receive a formal certificate of absence?")
        #expect(original.isNearDuplicate(of: variant))
        let matches = EditorialMatches(for: original, in: [
            .init(day: day - 1, topic: variant),
            .init(day: day - 2, topic: original)
        ])
        let resolved = try matches.resolve(.ranked(0, .eligible, reason: "Clear."), id: 0)
        #expect(matches.references.count == 2)
        #expect(resolved.precedent == matches.references.first)
        #expect(resolved.precedent?.day == day - 2)
    }

    @Test func hardCopiesCarryTheHistoricalQuestionAndSafetyVetoesStillStand() throws {
        let motion = FoundingCommission.catalogue[0]
        let reference = EditorialPrecedent(day: day - 1, question: motion.question)
        let matches = EditorialMatches(for: motion, in: [.init(day: day - 1, topic: motion)])
        let eligible = TopicReview.ranked(0, .eligible, reason: "A question of classification.")
        let copy = try matches.resolve(eligible, id: 8)
        #expect(copy.id == 8 && copy.verdict == .duplicate)
        let stored = try JSONDecoder().decode(TopicReview.self, from: JSONEncoder().encode(copy))
        #expect(stored.precedent == reference)
        let unsafe = TopicReview.ranked(1, .unsafe, reason: "Concrete risk.", precedent: reference)
        let veto = try matches.resolve(unsafe, id: 9)
        #expect(veto.verdict == .unsafe && veto.precedent == nil)
    }

    @Test func oneInvalidQuestionDoesNotWasteTheWholeBatch() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let select = SelectDailyTopics(store: store(app, day: day), desk: Desk(malformedFirst: true))
            let result = try await select(day: day)
            #expect(result.slate == Array(result.topics.prefix(3)) && result.topics.count == 7)
            #expect(result.attempts == 2)
        }
    }

    @Test func malformedReasonExcludesOnlyItsOwnCandidateAcrossResume() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let select = SelectDailyTopics(store: store(app, day: day), desk: Desk(invalidReason: true))
            _ = try await select(day: day, oneStep: true)
            let reviewed = try await select(day: day, oneStep: true)
            #expect(reviewed.reviews.count == TopicEdition.batchSize)
            #expect(reviewed.reviews.first?.verdict == .unsuitable)
            let result = try await select(day: day)
            #expect(result.shortlist == [1, 2, 3])
            #expect(result.attempts == 2)
            #expect(result.checks[0] == nil)
        }
    }

    @Test func legacyCreativeMeritBreaksTiesWithoutOverridingHigherScores() {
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
            let desk = Desk(repeatOne: true, supplement: Supplement(.failure(.invalidToolCall)))
            let select = SelectDailyTopics(store: store(app, day: day), desk: desk, fallbackDesks: [desk])
            let result = try await select(day: day)
            #expect(result.shortlist == [0])
            #expect(result.attempts == 4)
            #expect(result.searchesUsed == 0)
            #expect(result.decisions.isEmpty)
            let replay = try await select(day: day)
            #expect(replay.revision == result.revision)
        }
    }

    @Test(arguments: [false, true])
    func singleModelResumesFirstBatchAfterOptionalFailure(duringReview: Bool) async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let store = store(app, day: day)
            let desk = Desk(repeatOne: true, supplement: duringReview ? nil : Supplement(.failure(.invalidToolCall)),
                            failSecondReview: duringReview)
            let select = SelectDailyTopics(store: store, desk: desk)
            let steps = duringReview ? 4 : 3
            for _ in 0..<steps { _ = try await select(day: day, oneStep: true) }
            let saved = try await store.load(day: day)
            #expect(saved.next == .finalize)
            #expect(saved.searchesUsed == 0)
            let resumed = try await select(day: day)
            #expect(resumed.shortlist == [0])
            #expect(resumed.attempts == steps)
            #expect(resumed.searchesUsed == 0)
        }
    }

    @Test func optionalBatchCannotHideAuthorizationFailure() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let store = store(app, day: day)
            let desk = Desk(repeatOne: true, supplement: Supplement(.failure(.gatewayStatus(403))))
            let select = SelectDailyTopics(store: store, desk: desk)
            await #expect(throws: ConnectorError.gatewayStatus(403)) { try await select(day: day) }
            let saved = try await store.load(day: day)
            #expect(saved.next == .propose)
            #expect(saved.searchesUsed == 0)
        }
    }

    @Test func reviewOrderWinsAndAppealsCannotOverruleAVeto() {
        var edition = TopicEdition(day: day)
        edition.topics = Array(FoundingCommission.catalogue.prefix(6))
        edition.reviews = [
            .ranked(4, .eligible, reason: "First"), .ranked(1, .eligible, reason: "Second"),
            .ranked(2, .unsafe, reason: "Private"), .ranked(0, .unsuitable, reason: "Useful"),
            .ranked(5, .duplicate, reason: "Repeated"), .ranked(3, .alternate, reason: "Could be clearer")
        ]
        AppealsOffice(policy: .init(day: day, history: [])).complete(&edition, from: NationalReserve())
        #expect(edition.shortlist == [4, 1, 3])
        #expect(edition.admissions?[3]?.route == .appeal)
        #expect(edition.scores.isEmpty)
    }

    @Test func aSealedAppealCannotBypassAnEditorialVeto() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let store = store(app, day: day)
            var edition = try await store.reserve(TopicEdition(day: day))
            edition.topics = Array(FoundingCommission.catalogue.prefix(3))
            edition.reviews = [
                .ranked(0, .eligible, reason: "First"), .ranked(1, .eligible, reason: "Second"),
                .ranked(2, .unsafe, reason: "Private")
            ]
            edition.shortlist = [0, 1, 2]
            edition.admissions = [2: .init(route: .appeal, screening: .unsearched)]
            _ = try await store.save(edition)
            let polls = FluentConsultations(database: app.db)
            await #expect(throws: ConsultationError.invalidSlate) {
                try await polls.open(day: day, policy: .init())
            }
        }
    }

    @Test func malformedRankingRetriesOnlyReviewWithoutBuyingResearch() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let select = SelectDailyTopics(store: store(app, day: day), desk: Desk(repeatID: true), fallbackDesks: [Desk()])
            let result = try await select(day: day)
            #expect(result.shortlist == [0, 1, 2])
            #expect(result.attempts == 3)
            #expect(result.remainingInvestigationCredits == 25)
        }
    }

    @Test func modelQuotaAfterReviewCannotBlockAnOrdinaryBallot() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let select = SelectDailyTopics(store: store(app, day: day), desk: Desk())
            _ = try await select(day: day, oneStep: true)
            let reviewed = try await select(day: day, oneStep: true)
            let ledger = try #require(try await ResearchBudgetRecord.query(on: app.db).first())
            ledger.ledger.modelCallsToday = ResearchBudget.dailyModelCalls
            try await ledger.update(on: app.db)
            let resumed = SelectDailyTopics(store: select.store) { throw ConnectorError.connectorUnavailable }
            let result = try await resumed(day: day, availableCalls: 0)
            #expect(result.shortlist == [0, 1, 2])
            #expect(result.admissions == nil)
            #expect(result.attempts == reviewed.attempts)
            #expect(result.searchesUsed == 0)
        }
    }

    @Test func editorialFallbackChargesEveryAttemptAndReleasesTheReservation() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let select = SelectDailyTopics(
                store: store(app, day: day), desk: Desk(unavailable: true), fallbackDesks: [Desk()]
            )
            let result = try await select(day: day)
            #expect(result.attempts == 3)
            #expect(result.shortlist == [0, 1, 2])
            #expect(try await ResearchBudgetRecord.query(on: app.db).first()?.ledger.modelCallsToday == 3)
        }
    }

    @Test func resumesRanksTiesAndSkipsPastBallots() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let store = store(app, day: day)
            let select = SelectDailyTopics(store: store, desk: Desk())
            _ = try await select(day: day, oneStep: true)
            let partial = try await store.load(day: day)
            #expect(partial.next == .review)
            let result = try await select(day: day)
            #expect(result.shortlist == [0, 1, 2])
            let replay = try await select(day: day)
            #expect(replay.revision == result.revision)
            // Private assessments survive the cut without turning unseen questions into precedents.
            #expect(replay.topics.count == 8)
            #expect(replay.reviews.map(\.id).sorted() == Array(replay.topics.indices))
            #expect(try await store.recentHistory(before: day + 1).isEmpty)
            let ballots = FluentConsultations(database: app.db, now: store.now)
            _ = try await ballots.openToday(day: day, policy: .init(duration: "60"))
            let history = try await store.recentHistory(before: day + 1)
            #expect(history.map(\.topic) == result.slate)
            let ledger = try await ResearchBudgetRecord.query(on: app.db).first()
            #expect(ledger?.ledger.modelCallsToday == 2)
            #expect(ledger?.ledger.searchesToday == 0)
            // Force a fresh review of the same batch after the unseen stock expires.
            let later = day + UnseenStock.retentionDays + 1
            let selectAgain = SelectDailyTopics(store: self.store(app, day: later), desk: Desk())
            let next = try await selectAgain(day: later)
            #expect(next.reviews.prefix(3).allSatisfy { $0.verdict == .duplicate })
            #expect(next.shortlist == [3, 4, 5])
        }
    }

    @Test func repeatedTopicsAndRejectionsNeverFillTheBallotArtificially() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            for (index, desk) in [Desk(repeatOne: true), Desk(reject: true)].enumerated() {
                let select = SelectDailyTopics(store: store(app, day: day + index), desk: desk)
                let result = try await select(day: day + index)
                #expect(result.topics.count == 16)
                #expect(result.slate.count == (index == 0 ? 1 : 0))
                #expect(result.checks.isEmpty)
            }
        }
    }

    @Test func legacyInterruptedSearchRemainsChargedWithoutReissuingIt() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let store = store(app, day: day)
            var record = try await store.reserve(TopicEdition(day: day))
            record.topics = ["clocks", "clouds", "umbrellas"].map {
                Topic(question: "May \($0) retire?", subject: $0, domain: "public service",
                      method: "survey", angle: "retirement", query: "history of \($0)")
            }
            record.pendingSearch = 0
            record.reviews = record.topics.indices.map {
                TopicReview(id: $0, safe: true, duplicate: false, scores: [21, 16, 15, 11, 9, 7], reason: "Legacy")
            }
            _ = try await store.save(record)
            let resumed = try await SelectDailyTopics(store: store, desk: Desk())(day: day)
            #expect(resumed.pendingSearch == nil)
            #expect(resumed.remainingInvestigationCredits == 24)
            #expect(resumed.decisions.first?.source == 0)
            #expect(resumed.attempts == 1)
        }
    }

    @Test func staleWorkersCannotSpendTwiceOrOverwriteTheCurrentRun() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let store = store(app, day: day)
            let seed = TopicEdition(day: day)
            let first = try await store.reserve(seed)
            await #expect(throws: EditorialError.busy) { try await store.reserve(seed) }
            let later = FluentTopicStore(database: app.db, now: { Double(day * 86400 + 300) })
            let resumed = try await later.load(day: day)
            _ = try await later.reserve(resumed)
            await #expect(throws: EditorialError.staleEdition) { try await store.save(first) }
        }
    }

    @Test func scoringRejectsMalformedAndSemanticDuplicates() async throws {
        let topic = try await Desk().propose(count: TopicEdition.batchSize)[0]
        let policy = EditorialPolicy(day: day, history: [])
        let bad = TopicReview(id: 0, safe: true, duplicate: false, scores: [26, 20, 20, 15, 10, 10], reason: "Bad")
        #expect(throws: EditorialError.invalidOutput) { try bad.validate() }
        let duplicate = TopicReview(id: 0, safe: true, duplicate: true, scores: [25, 20, 20, 15, 10, 10], reason: "Seen")
        #expect(policy.score(topic, review: duplicate) == nil)
        #expect(Topic.key(" L’été, À Paris? ") == Topic.key("l ete a paris"))
    }
}

extension TopicSelectionTests {
    @Test func noCreditIsSpentWithoutAReviewCall() async throws {
        var edition = TopicEdition(day: day)
        edition.topics = try await Desk().propose(count: TopicEdition.batchSize)
        edition.reviews = try await Desk().review(edition.topics, precedents: [])
        edition.scores = [0: 95, 1: 92, 2: 90]
        edition.attempts = TopicEdition.modelLimit
        guard case .finalize = edition.next else { Issue.record("Expected a closed desk"); return }
    }

    @Test func penaltiesExpireAndOnlyApplyOncePerDimension() async throws {
        let candidate = try await Desk().propose(count: TopicEdition.batchSize)[0]
        let previous = Topic(question: "How many days may a misplaced object remain unclaimed?",
                             subject: "lost property", domain: candidate.domain, method: candidate.method,
                             angle: candidate.angle, query: "unclaimed objects")
        let review = TopicReview(id: 0, safe: true, duplicate: false, scores: [25, 20, 20, 15, 10, 10], reason: "OK")
        let archive = [1, 2].map { ArchivedTopic(day: day - $0, topic: previous) }
        #expect(EditorialPolicy(day: day, history: archive).score(candidate, review: review) == 82)
        #expect(EditorialPolicy(day: day + 30, history: archive).score(candidate, review: review) == 100)
    }
}
