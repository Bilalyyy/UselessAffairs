import Fluent
import FluentSQLiteDriver
import Foundation
import Testing
import VaporTesting
@testable import UselessAffairs

struct WinningCaseTests {
    private struct Search: WebSearch {
        func quota(timeout: Duration) async throws -> SearchQuota {
            try SearchQuota(limit: 1000, used: 5, keyLimit: nil, keyUsed: 5)
        }

        func search(_ query: String, timeout: Duration) async throws -> SearchEvidence {
            #expect(query == "new evidence")
            return SearchEvidence(retrievedAt: Date(), sources: [.init(url: "https://example.org/new", excerpt: "New")])
        }
    }

    private struct Planner: InvestigationPlanner {
        var followUp = false
        var abstain = false
        var failedAttempts: UInt64 = 0
        var repeatQuery = false
        var finalReview = false
        let maximumUsagePerCall = ModelUsage(tokens: 16_384, microUSD: 0)

        func nextAction(for plan: InvestigationPlan, budget: InvestigationBudget) async throws -> PlannerDecision {
            #expect(plan.question == "Should clouds wear hats?")
            #expect(plan.sources.first?.url == "https://example.org/1")
            #expect(plan.queries.first == "cloud hats")
            #expect(!plan.choices.contains(.assessQuestion))
            if plan.debate != nil {
                #expect(plan.facts["screeningSourceCount"] == 1)
                if plan.queries.count == 1 { #expect(plan.choices == [.searchWeb]) }
            } else {
                #expect(plan.choices.contains(.citeSources))
            }
            let usage = ModelUsage(tokens: 100, microUSD: 0)
            if plan.queries.count == 1 {
                #expect(plan.sources.count == 1)
                #expect(budget.remainingToolCalls == 20)
                #expect(budget.remainingSteps == 41)
                #expect(budget.remainingModelUsage.tokens == 21 * 16_384)
                #expect(plan.facts["remainingSearches"] == 20)
                if followUp { return PlannerDecision(query: "new evidence", usage: usage) }
            } else {
                #expect(plan.queries == ["cloud hats", "new evidence"])
                #expect(budget.remainingToolCalls == (finalReview ? 0 : 19))
                #expect(budget.remainingModelUsage.tokens == (21 - failedAttempts) * 16_384 - 100)
                if repeatQuery { return PlannerDecision(query: "NEW Evidence?", usage: usage) }
                if finalReview {
                    #expect(budget.remainingSteps == 1)
                    #expect(plan.facts["remainingSearches"] == 0)
                    #expect(plan.choices == [.citeSources])
                }
            }
            if plan.debate != nil {
                #expect(plan.choices.contains(.citeSources))
                let finding = WebFinding(
                    summary: "Clouds shall remain bareheaded.", citations: [1, 2],
                    reason: "The Ministry ranks freedom of movement above the dignity of formal headwear.",
                    position: .antithesis, reply: "Dignity cannot justify a grounded cloud."
                )
                return PlannerDecision(finding: finding, usage: usage)
            }
            if abstain {
                return PlannerDecision(withholdingReason: "No <script> confirms consent.", usage: usage)
            }
            return PlannerDecision(finding: .init(summary: "Plausible.", citations: [1], reason: "The cloud has a cap."), usage: usage)
        }
    }

    private func prepare(_ app: Application) async throws {
        try await configure(app)
        try await app.autoMigrate()
    }

    private func edition(day: Int) -> TopicEdition {
        var value = TopicEdition(day: day)
        value.topics = ["Which socks are missing?", "Should clouds wear hats?", "Do pigeons commute?",
                        "Do clocks deserve breaks?", "Are spoons underused?"].enumerated().map { id, question in
            Topic(question: question, subject: "matter", domain: "test", method: "survey", angle: "status",
                  query: id == 1 ? "cloud hats" : "other query \(id)")
        }
        value.attempts = 6
        value.shortlist = [2, 1, 0]
        for id in 0..<4 {
            value.checks[id] = SearchEvidence(retrievedAt: Date(timeIntervalSince1970: 1), sources: [
                .init(url: "https://example.org/\(id)", excerpt: "Source \(id)")
            ])
            value.decisions.append(.init(id: id, source: id == 3 ? 0 : 1, reason: "Research lead"))
        }
        value.decisions.append(.init(id: 4, source: 0, reason: "Interrupted"))
        return value
    }

    @discardableResult
    private func open(
        _ app: Application, day: Int = 42, vote: Bool = true, debate: Debate? = nil, appeal: Bool = false
    ) async throws -> Consultation {
        let row = TopicRecord()
        row.id = day
        var value = edition(day: day)
        if let debate {
            value.topics[1].debate = debate
            value.scores[1] = 71
            value.reviews = [.init(id: 1, safe: true, duplicate: false, scores: [4, 2, 1, 1, 8, 8, 3], reason: "Filed.")]
            if appeal {
                value.admissions = [1: .init(route: .appeal, screening: .unsearched)]
                value.checks[1] = nil
                value.decisions.removeAll { $0.id == 1 }
            }
            value.topics[1].fictionalExhibit = "The <script> hat has filed for altitude pay."
        }
        row.edition = value
        row.slate = row.edition.slate
        row.busyUntil = 0
        try await row.create(on: app.db)
        let polls = FluentConsultations(database: app.db, now: { 100 })
        let poll = try await polls.open(day: day, policy: .init(duration: "60"))
        if vote { _ = try await polls.vote(day: day, candidate: 1, marker: "one") }
        return poll
    }

    private func worker(
        _ app: Application, at time: Double, followUp: Bool = false, abstain: Bool = false, failedAttempts: UInt64 = 0
    ) -> RunDueInvestigation {
        let queue = FluentWinningCaseQueue(database: app.db, now: { time })
        let store = FluentInvestigationStore(database: app.db, now: { time })
        return RunDueInvestigation(queue: queue) { item in
            let planner = Planner(followUp: followUp, abstain: abstain, failedAttempts: failedAttempts)
            let limits = try item.limits(modelAllowance: OpenRouterPlanner.researchAllowance, perCall: planner.maximumUsagePerCall)
            return RunInvestigation(planner: planner, store: store, limits: limits, webSearch: Search())
        }
    }

    @Test func migrationSchedulesExistingBallotsAndIsolatesMissingEditions() async throws {
        try await withApp(configure: prepare) { app in
            // Keep the drop and rebuild on one connection so another pooled
            // SQLite connection cannot reuse the pre-rollback schema.
            try await app.db.withConnection { db in
                let migration = CreateConsultationSchedule()
                let publication = AddSittingPublication()
                let suspension = AddCaseSuspension()
                try await suspension.revert(on: db)
                try await publication.revert(on: db)
                try await migration.revert(on: db)
                let row = ConsultationRecord()
                row.id = 41
                row.poll = try Consultation(
                    day: 41, options: [.init(id: 1, question: "May a puddle request an umbrella?")],
                    now: 90, duration: 0
                )
                row.signingKey = Data(repeating: 0, count: 32)
                try await row.create(on: db)
                try await migration.prepare(on: db)
                try await publication.prepare(on: db)
                try await suspension.prepare(on: db)
            }
            let entry = try await ConsultationSchedule.find(41, on: app.db)
            #expect(entry?.nextAttempt == 90)
            #expect(entry?.ready == nil)
            #expect(entry?.suspension == nil)
            try await open(app)
            await #expect(throws: ConsultationError.self) { try await worker(app, at: 160)() }
            #expect(try await ConsultationSchedule.find(41, on: app.db)?.suspension == .invalidRecord)
            let report = try #require(try await worker(app, at: 161)())
            #expect(report.investigation.id == "consultation-42")
        }
    }

    @Test func startsAtDeadlineAndReusesOnlyWinnerEvidence() async throws {
        try await withApp(configure: prepare) { app in
            try await open(app)
            #expect(try await worker(app, at: 159.9)() == nil)
            #expect(try await InvestigationRecord.query(on: app.db).count() == 0)
            let report = try #require(try await worker(app, at: 160)())
            #expect(report.progress.isComplete)
            #expect(report.progress.actions == [.assessQuestion, .searchWeb, .recordSearch, .citeSources])
            #expect(report.progress.sources.count == 1)
            #expect(!report.progress.acceptsWebEvidence(.requested("CLOUD  HATS")))
            #expect(try await worker(app, at: 1000)() == nil)
            let ledger = try #require(try await ResearchBudgetRecord.query(on: app.db).first())
            #expect(ledger.ledger.modelCallsToday == 1)
            #expect(ledger.ledger.searchesToday == 0)
        }
    }

    @Test func earlierSelectionDoesNotAppearAsFreeOnTheDecree() async throws {
        try await withApp(configure: prepare) { app in
            // The fixture provides an existing slate without any Treasury entries.
            try await open(app)
            _ = try await worker(app, at: 160)()
            try await app.testing().test(.GET, "/decrees/1", afterResponse: { response async in
                let html = response.body.string
                #expect(response.status == .ok)
                #expect(!html.contains("Preliminary assessment"))
                #expect(html.contains("Investigation · M$ 1,000"))
                #expect(html.contains("Public consultation · M$ 510"))
                #expect(html.contains("Official publication · M$ 250"))
                #expect(html.contains("Total recorded · M$ 1,760"))
            })
        }
    }

    @Test func lateWakeResumesWithOneNewDebitAndNoRepeatedSearch() async throws {
        try await withApp(configure: prepare) { app in
            try await open(app)
            let first = try #require(try await worker(app, at: 500, followUp: true)(oneStep: true))
            #expect(!first.progress.isComplete)
            #expect(try await PublishedDecreeRecord.query(on: app.db).count() == 0)
            #expect(try await worker(app, at: 799.9)() == nil)
            let next = try #require(try await worker(app, at: 800)())
            #expect(next.progress.isComplete)
            #expect(next.previousStepCount == 5)
            #expect(next.progress.sources.count == 2)
            let published = try await FluentPublishedDecreeReader(database: app.db).latest(limit: 20)
            #expect(published.count == 1)
            let decree = try #require(published.first?.content)
            #expect(decree.outcome == .ruling)
            #expect(decree.sources == ["https://example.org/1"])
            #expect(decree.decision == "Plausible.")
            #expect(decree.reason == "The cloud has a cap.")
            let ledger = try #require(try await ResearchBudgetRecord.query(on: app.db).first())
            #expect(ledger.ledger.modelCallsToday == 2)
            #expect(ledger.ledger.searchesToday == 1)
        }
    }

    @Test func disputedCaseResumesAndPublishesAnExplicitPreferenceWithoutCitingFiction() async throws {
        try await withApp(configure: prepare) { app in
            let debate = Debate(thesis: "Formal headwear dignifies the sky.",
                                antithesis: "A brim impedes the free movement of clouds.")
            try await open(app, debate: debate)
            let first = try #require(try await worker(app, at: 200, followUp: true)(oneStep: true))
            #expect(first.progress.queries == ["cloud hats", "new evidence"])
            let report = try #require(try await worker(app, at: 501)())
            #expect(report.previousStepCount == 5)
            let published = try await FluentPublishedDecreeReader(database: app.db).latest(limit: 20)
            let decree = try #require(published.first?.content)
            #expect(decree.debate == debate)
            #expect(decree.position == .antithesis)
            #expect(decree.reply == "Dignity cannot justify a grounded cloud.")
            #expect(decree.sources == ["https://example.org/1", "https://example.org/new"])
            #expect(try await ResearchBudgetRecord.query(on: app.db).first()?.ledger.searchesToday == 1)
            for path in ["/decrees/1", "/consultations/42"] {
                try await app.testing().test(.GET, path, afterResponse: { response async in
                    let html = response.body.string
                    #expect(response.status == .ok)
                    #expect(html.contains("Fictional filing"))
                    #expect(html.contains("The &lt;script&gt; hat"))
                    #expect(!html.contains("<script>"))
                    if path == "/decrees/1" {
                        #expect(html.contains(debate.thesis))
                        #expect(html.contains(debate.antithesis))
                        #expect(html.contains("<h2>Motion</h2>"))
                        #expect(html.contains("<h2>Opposition</h2>"))
                        #expect(html.contains("Response to the objection"))
                        #expect(html.contains("Dignity cannot justify a grounded cloud."))
                        #expect(html.contains("<h2>Ministerial decree</h2>"))
                        #expect(html.contains("Opposition upheld"))
                        #expect(!html.contains("Antithesis"))
                        #expect(html.contains(decree.reason))
                    }
                })
            }
        }
    }

    private struct Exhausted: WebSearch {
        func quota(timeout: Duration) async throws -> SearchQuota {
            try SearchQuota(limit: 1000, used: 1000, keyLimit: nil, keyUsed: 1000)
        }

        func search(_ query: String, timeout: Duration) async throws -> SearchEvidence {
            Issue.record("No search credit remains")
            throw InvestigationError.searchBudgetExceeded
        }
    }

    private struct Minister: InvestigationPlanner {
        let position: Debate.Position
        let maximumUsagePerCall = ModelUsage(tokens: 16_384, microUSD: 0)

        func nextAction(for plan: InvestigationPlan, budget: InvestigationBudget) async throws -> PlannerDecision {
            #expect(plan.choices == [.citeSources])
            #expect(plan.allowsAbstention == (position == .open))
            return PlannerDecision(finding: .init(
                summary: position == .open ? "The debate remains open until a cloud enters a hat shop." : "Hats are optional.",
                citations: position == .open ? [2] : [],
                reason: "The Ministry recognises a right to shade.",
                position: position, reply: "A cloud may already be providing shade."
            ), usage: .init(tokens: 90, microUSD: 0))
        }
    }

    @Test func noQuotaAndNoSourcesStillProduceAPublicRuling() async throws {
        try await withApp(configure: prepare) { app in
            let debate = Debate(thesis: "Hats confer dignity.", antithesis: "Hats impede travel.")
            try await open(app, debate: debate, appeal: true)
            let queue = FluentWinningCaseQueue(database: app.db, now: { 200 })
            let run = RunDueInvestigation(queue: queue) { item in
                let planner = Minister(position: .alternative)
                return try RunInvestigation(
                    planner: planner, store: FluentInvestigationStore(database: app.db, now: { 200 }),
                    limits: item.limits(modelAllowance: OpenRouterPlanner.researchAllowance, perCall: planner.maximumUsagePerCall),
                    webSearch: Exhausted()
                )
            }
            let report = try #require(try await run())
            #expect(report.progress.sources.isEmpty)
            #expect(report.progress.isComplete)
            let html = try await app.testing().sendRequest(.GET, "/decrees/1").body.string
            #expect(html.contains("Alternative ruling"))
            #expect(html.contains("The Ministry accepts full responsibility."))
            #expect(!html.contains("Debate left open"))
            let ledger = try #require(try await ResearchBudgetRecord.query(on: app.db).first())
            #expect(ledger.ledger.searchesToday == 0)
            #expect(ledger.ledger.modelCallsToday == 1)
            let reserve = try await FluentTopicStore(database: app.db, now: { 201 }).nationalReserve(before: 43)
            #expect(reserve.entries.isEmpty)
        }
    }

    @Test func anOpenDecreeIsPublicAndCanOnlyReturnAfterRevision() async throws {
        try await withApp(configure: prepare) { app in
            let debate = Debate(thesis: "Hats confer dignity.", antithesis: "Hats impede travel.")
            try await open(app, debate: debate)
            _ = try await worker(app, at: 200, followUp: true)(oneStep: true)
            let store = FluentInvestigationStore(database: app.db, now: { 501 })
            let queue = FluentWinningCaseQueue(database: app.db, now: { 501 })
            let finish = RunDueInvestigation(queue: queue) { item in
                let planner = Minister(position: .open)
                var limits = try item.limits(modelAllowance: OpenRouterPlanner.researchAllowance,
                                             perCall: planner.maximumUsagePerCall)
                limits.maximumToolCalls = 2
                return RunInvestigation(planner: planner, store: store, limits: limits)
            }
            let report = try #require(try await finish())
            #expect(report.progress.leavesDebateOpen)
            #expect(try await queue.prepareNext() == nil)
            let html = try await app.testing().sendRequest(.GET, "/decrees/1").body.string
            #expect(html.contains("Ministerial abstention"))
            #expect(html.contains("Debate left open"))
            #expect(html.contains("until a cloud enters a hat shop"))
            #expect(html.contains("https://example.org/new"))
            let topics = FluentTopicStore(database: app.db, now: { 502 })
            let reserve = try await topics.nationalReserve(before: 46)
            let candidate = try #require(reserve.entries.first)
            #expect(candidate.requiresRevision)
            #expect(reserve.available(on: 46).isEmpty)
            let job = try #require(ReserveRefinement(candidate))
            #expect(job.isReconsideration)
            #expect(!job.permits(candidate.topic, history: []))
            for day in [13, 71, 72, Sitting.firstEdition(on: 42), Sitting.firstEdition(on: 72)] {
                let seed = Investigation(id: Investigation.id(forConsultation: day), question: report.investigation.question,
                                         source: "Fixture", observations: [], method: .question, webEnabled: true, debate: debate)
                let session = try await store.acquire(seed)
                #expect(try await store.mayAbstain(in: session) == (Sitting.day(of: day) == 72))
                if day == 71 {
                    // Another worker could have prepared its plan before the open decree committed.
                    var journal = InvestigationProgress.pending
                    for step in report.progress.steps.dropLast() {
                        journal = InvestigationProgress(steps: journal.steps + [step])
                        try await store.save(journal, in: session)
                    }
                    await #expect(throws: InvestigationError.invalidCheckpoint) {
                        try await store.save(report.progress, in: session)
                    }
                }
                try await store.release(session)
            }
        }
    }

    @Test func countingSettlesAcceptedBallotsOnceAtTransferIncludingFlaggedVotes() async throws {
        try await withApp(configure: prepare) { app in
            _ = try await open(app, vote: false)
            let polls = FluentConsultations(database: app.db, now: { 105 })
            for number in 1...6 {
                #expect(try await polls.vote(day: 42, candidate: 1, marker: "m\(number)") == .accepted)
            }
            #expect(try await polls.vote(day: 42, candidate: 1, marker: "m1") == .duplicate)
            #expect(try await polls.vote(day: 42, candidate: 99, marker: "other") == .invalid)
            let treasury = FluentTreasury(database: app.db)
            let id = Investigation.id(forConsultation: 42)
            let before = try await treasury.journal(for: id)
            #expect(before.charges.map(\.service) == [.opening])
            let queue = FluentWinningCaseQueue(database: app.db, now: { 160 })
            _ = try #require(try await queue.prepareNext())
            _ = try #require(try await worker(app, at: 461)())
            let journal = try await treasury.journal(for: id)
            #expect(journal.charges.map(\.service) == [.opening, .counting, .publication])
            #expect(journal.charges.map(\.units) == [1, 6, 1])
            let statement = try await treasury.expenditure(in: BudgetPeriod(Date(timeIntervalSince1970: 461)))
            #expect(statement.administration == 250)
            #expect(statement.consultation == 560)
            #expect(statement.research == 1_000)
            #expect(statement.total == 1_810)
            #expect(statement.total == CaseExpenditure(journal).total)
            #expect(try await treasury.expenditures(for: [id])[id] == CaseExpenditure(journal))
        }
    }

    @Test func transferAcrossMidnightPostsInTheNewMonth() async throws {
        // The queue uses a synchronous clock. Serialize the simulated first
        // tick so every subsequent transaction sees the new year.
        final class Clock: @unchecked Sendable {
            private let lock = NSLock()
            private var first = true

            func tick(midnight: TimeInterval) -> TimeInterval {
                lock.withLock {
                    defer { first = false }
                    return first ? midnight - 1 : midnight
                }
            }
        }
        try await withApp(configure: prepare) { app in
            try await open(app)
            let midnight = try Date("2027-01-01T00:00:00Z", strategy: .iso8601)
            let clock = Clock()
            let queue = FluentWinningCaseQueue(database: app.db, now: {
                clock.tick(midnight: midnight.timeIntervalSince1970)
            })
            let item = try #require(try await queue.prepareNext())
            let treasury = FluentTreasury(database: app.db)
            let journal = try await treasury.journal(for: item.seed.id)
            #expect(journal.charges.last?.recordedAt == midnight)
            let december = try await treasury.expenditure(in: BudgetPeriod(midnight.addingTimeInterval(-1)))
            let january = try await treasury.expenditure(in: BudgetPeriod(midnight))
            #expect(december.ballots.units == 0)
            #expect(january.ballots == ServiceTotal(units: 1, amount: 10))
        }
    }

    @Test func abstentionIncursOnlyTheOpeningChargeForThePoll() async throws {
        try await withApp(configure: prepare) { app in
            _ = try await open(app, vote: false)
            let queue = FluentWinningCaseQueue(database: app.db, now: { 160 })
            let item = try #require(try await queue.prepareNext())
            let journal = try await FluentTreasury(database: app.db).journal(for: item.seed.id)
            #expect(journal.charges.map(\.service) == [.opening])
            #expect(CaseExpenditure(journal).consultation == 500)
        }
    }

    @Test func concurrentWakesStartOnlyOneCase() async throws {
        try await withApp(configure: prepare) { app in
            try await open(app)
            let run = worker(app, at: 200)
            async let a = run()
            async let b = run()
            let reports = try await [a, b]
            #expect(reports.compactMap { $0 }.count == 1)
            #expect(try await InvestigationRecord.query(on: app.db).count() == 1)
        }
    }

    @Test func noVotesAndTiesFollowTheFrozenRanking() async throws {
        try await withApp(configure: prepare) { app in
            var poll = try await open(app, vote: false)
            let original = edition(day: poll.day)
            #expect(try WinningCase(poll: poll, edition: original, now: 160).seed.question == original.topics[2].question)
            _ = try poll.cast(0, duplicate: false, at: 105)
            _ = try poll.cast(1, duplicate: false, at: 106)
            #expect(try WinningCase(poll: poll, edition: original, now: 160).seed.question == original.topics[1].question)
            var invalid = original
            invalid.checks[1] = nil
            #expect(throws: ConsultationError.invalidSlate) { try WinningCase(poll: poll, edition: invalid, now: 160) }
        }
    }

    @Test func finalCheckpointSurvivesMissingAcknowledgement() async throws {
        try await withApp(configure: prepare) { app in
            try await open(app)
            let queue = FluentWinningCaseQueue(database: app.db, now: { 200 })
            let item = try #require(try await queue.prepareNext())
            let runner = try worker(app, at: 200).makeRunner(item)
            _ = try await runner(item.seed)
            #expect(try await PublishedDecreeRecord.query(on: app.db).count() == 0)
            #expect(try await worker(app, at: 501)() == nil)
            try await queue.finish(item)
            let records = try await PublishedDecreeRecord.query(on: app.db).all()
            #expect(records.count == 1)
            #expect(records.first?.content?.issuedAt == Date(timeIntervalSince1970: 501))
            let journal = try await FluentTreasury(database: app.db).journal(for: item.seed.id)
            #expect(journal.charges.map(\.service) == [.opening, .counting, .publication])
            #expect(journal.charges.last?.recordedAt == records.first?.content?.issuedAt)
            #expect(try await ConsultationSchedule.query(on: app.db).count() == 0)
            #expect(try await ResearchBudgetRecord.query(on: app.db).first()?.ledger.modelCallsToday == 1)
        }
    }

    @Test func withholdingPublishesEscapedReasonsAndExaminedSources() async throws {
        try await withApp(configure: prepare) { app in
            try await open(app)
            _ = try await worker(app, at: 200, abstain: true)()
            try await app.testing().test(.GET, "/decrees/1", afterResponse: { response async in
                let html = response.body.string
                #expect(response.status == .ok)
                #expect(html.contains("MUA-DEC-42"))
                #expect(html.contains("The Ministry withholds a determination."))
                #expect(html.contains("No &lt;script&gt; confirms consent."))
                #expect(html.contains("Sources examined"))
                #expect(html.contains("https://example.org/1"))
                #expect(html.contains("/consultations/42"))
                #expect(!html.contains("Source 1"))
                #expect(!html.contains("cloud hats"))
                #expect(!html.contains("<script>"))
            })
        }
    }

    @Test func rejectsInvalidPublicationEvidenceAndMissingReasons() async throws {
        try await withApp(configure: prepare) { app in
            try await open(app)
            let queue = FluentWinningCaseQueue(database: app.db, now: { 200 })
            let item = try #require(try await queue.prepareNext())
            let invalid: [InvestigationStep] = [
                .cited(.init(summary: "Yes.", citations: [2], reason: "Observed.")),
                .cited(.init(summary: "Yes.", citations: [1])),
                .inconclusive("  "), .withheld, .concluded
            ]
            for step in invalid {
                let progress = InvestigationProgress(steps: item.initial.steps + [step])
                #expect(throws: InvestigationError.invalidCheckpoint) {
                    try Decree(case: item, progress: progress, issuedAt: Date())
                }
            }
        }
    }

    @Test func conflictingPublicationChargeKeepsTheCompletedCasePending() async throws {
        try await withApp(configure: prepare) { app in
            try await open(app)
            let queue = FluentWinningCaseQueue(database: app.db, now: { 200 })
            let item = try #require(try await queue.prepareNext())
            let runner = try worker(app, at: 200).makeRunner(item)
            _ = try await runner(item.seed)

            // Simulate an inconsistent restore. A failed posting must leave
            // neither a visible decree nor a missing queue entry.
            let treasury = FluentTreasury(database: app.db)
            try await treasury.post(.publication, for: item.seed.id, at: Date(timeIntervalSince1970: 199))
            do {
                try await queue.finish(item)
                Issue.record("A publication charge was duplicated.")
            } catch {
                #expect((error as? any DatabaseError)?.isConstraintFailure == true)
            }
            #expect(try await PublishedDecreeRecord.query(on: app.db).count() == 0)
            #expect(try await ConsultationSchedule.find(item.day, on: app.db) != nil)
            let journal = try await treasury.journal(for: item.seed.id)
            #expect(journal.charges.map(\.service) == [.opening, .counting, .publication])
            // An interrupted worker leaves the completed journal for the next wake.
            #expect(try await worker(app, at: 500)(scheduled: true) == nil)
            #expect(try await ConsultationSchedule.find(item.day, on: app.db)?.suspension == .invalidRecord)
            #expect(try await PublishedDecreeRecord.query(on: app.db).count() == 0)
        }
    }

    @Test func referenceConflictPreservesQueueAndExistingPublication() async throws {
        try await withApp(configure: prepare) { app in
            try await open(app)
            let existing = PublishedDecreeRecord()
            existing.reference = "MUA-DEC-42"
            existing.title = "Earlier decree"
            try await existing.create(on: app.db)
            await #expect(throws: InvestigationError.invalidCheckpoint) {
                try await worker(app, at: 200)()
            }
            #expect(try await ConsultationSchedule.query(on: app.db).count() == 1)
            #expect(try await PublishedDecreeRecord.query(on: app.db).first()?.title == "Earlier decree")
        }
    }
}

extension WinningCaseTests {
    enum RecoverySource: CaseIterable { case checkpoint, legacyIncident }

    @Test(arguments: RecoverySource.allCases)
    func blockedDuplicateResumesAtFinalReviewWithoutEvenAQuotaRequest(source: RecoverySource) async throws {
        try await withApp(configure: prepare) { app in
            let debate = Debate(thesis: "Hats dignify the sky.", antithesis: "A brim impedes movement.")
            try await open(app, debate: debate)
            let first = try #require(try await worker(app, at: 160, followUp: true)(oneStep: true))
            let log = FluentInvestigationDiagnostics(database: app.db)
            let queue = FluentWinningCaseQueue(database: app.db, now: { 460 })
            let blocked = RunDueInvestigation(queue: queue, diagnostics: .init(record: log.record)) { item in
                let planner = Planner(repeatQuery: true)
                return try RunInvestigation(
                    planner: planner, store: FluentInvestigationStore(database: app.db, now: { 460 }),
                    limits: item.limits(modelAllowance: OpenRouterPlanner.researchAllowance, perCall: planner.maximumUsagePerCall),
                    webSearch: Search()
                )
            }
            await #expect(throws: InvestigationError.invalidPlan) { try await blocked() }
            let incident = try #require(try await InvestigationIncidentRecord.query(on: app.db).first())
            #expect(incident.cause == "repeatedQuery")
            #expect(incident.step == first.progress.steps.count + 1)
            let saved = try #require(try await InvestigationRecord.find(first.investigation.id, on: app.db))
            #expect(saved.progress.blockedSearchStep == incident.step)
            #expect(saved.progress.steps == first.progress.steps)
            switch source {
            case .checkpoint:
                // An operational log has shorter retention than a pending case.
                try await InvestigationIncidentRecord.query(on: app.db).delete()
            case .legacyIncident:
                // Simulate a worker that stopped before this field existed.
                saved.progress = first.progress
                try await saved.update(on: app.db)
            }
            // A later incident at the same checkpoint must not reopen research.
            await log.record(.init(stage: .determination, day: 42, step: 6), error: ConnectorError.invalidResponse)
            let retry = FluentWinningCaseQueue(database: app.db, now: { 760 })
            let finish = RunDueInvestigation(queue: retry) { item in
                #expect(item.finalReviewOnly)
                let planner = Planner(failedAttempts: 1, finalReview: true)
                // Deliberately omit the web adapter. Even a quota read would fail.
                return try RunInvestigation(
                    planner: planner, store: FluentInvestigationStore(database: app.db, now: { 760 }),
                    limits: item.limits(modelAllowance: OpenRouterPlanner.researchAllowance, perCall: planner.maximumUsagePerCall)
                )
            }
            let result = try #require(try await finish())
            #expect(result.previousStepCount == first.progress.steps.count)
            #expect(result.progress.queries == first.progress.queries)
            #expect(result.progress.actions.last == .citeSources)
            #expect(result.progress.blockedSearchStep == nil)
            #expect(try await PublishedDecreeRecord.query(on: app.db).count() == 1)
            let budget = try #require(try await ResearchBudgetRecord.query(on: app.db).first())
            #expect(budget.ledger.searchesToday == 1)
            #expect(budget.ledger.modelCallsToday == 3)
        }
    }

    @Test func screeningAloneOrUnrelatedIncidentsCannotCloseResearch() async throws {
        try await withApp(configure: prepare) { app in
            let debate = Debate(thesis: "Hats dignify the sky.", antithesis: "A brim impedes movement.")
            try await open(app, debate: debate)
            let queue = FluentWinningCaseQueue(database: app.db, now: { 160 })
            _ = try #require(try await queue.prepareNext())
            let log = FluentInvestigationDiagnostics(database: app.db)
            func duplicate(day: Int, step: Int, switching: Bool = false) async {
                await log.record(.init(
                    stage: .validation, day: day, step: step, action: .searchWeb,
                    evidenceIssue: .repeatedQuery, switchingModel: switching
                ), error: InvestigationError.invalidPlan)
            }
            await duplicate(day: 42, step: 4)
            _ = try #require(try await worker(app, at: 460, followUp: true)(oneStep: true))
            await duplicate(day: 43, step: 6)
            await duplicate(day: 42, step: 6, switching: true)
            let result = try #require(try await worker(app, at: 760)())
            #expect(result.progress.isComplete)
        }
    }

    private struct FailedDetermination: InvestigationPlanner {
        let maximumUsagePerCall = ModelUsage(tokens: 16_384, microUSD: 0)
        var unavailable = false

        func nextAction(for plan: InvestigationPlan, budget: InvestigationBudget) async throws -> PlannerDecision {
            #expect(!plan.choices.contains(.searchWeb))
            if unavailable { throw ConnectorError.gatewayStatus(429) }
            return PlannerDecision(
                finding: .init(summary: "Private draft", citations: [99], reason: "Private rationale"),
                usage: .zero
            )
        }
    }

    @Test func finalReviewLogsEachFailureAndPreservesTheCaseForTheNextWake() async throws {
        try await withApp(configure: prepare) { app in
            try await open(app)
            let initial = try #require(try await worker(app, at: 160, followUp: true)(oneStep: true))
            let queue = FluentWinningCaseQueue(database: app.db, now: { 460 })
            let log = FluentInvestigationDiagnostics(database: app.db)
            let runner = RunDueInvestigation(queue: queue, diagnostics: .init(record: log.record)) { item in
                let primary = FailedDetermination(unavailable: true)
                var limits = try item.limits(
                    modelAllowance: OpenRouterPlanner.researchAllowance, perCall: primary.maximumUsagePerCall
                )
                limits.maximumToolCalls = 2 // Both receipts already committed. Only a decision is possible.
                return RunInvestigation(
                    planner: primary, store: FluentInvestigationStore(database: app.db, now: { 460 }),
                    limits: limits, fallbackPlanners: [FailedDetermination()]
                )
            }

            await #expect(throws: InvestigationError.invalidPlan) { try await runner() }
            let incidents = try await InvestigationIncidentRecord.query(on: app.db).sort(\.$id).all()
            #expect(incidents.map(\.stage) == ["determination", "validation"])
            #expect(incidents.map(\.cause) == ["http_429", "unknownCitation"])
            #expect(incidents.map(\.planner) == [0, 1])
            #expect(incidents.map(\.switchingModel) == [true, false])
            #expect(incidents.compactMap(\.action) == ["citeSources"])
            #expect(incidents.allSatisfy { $0.day == 42 && $0.step == 6 })
            let saved = try #require(try await InvestigationRecord.find(initial.investigation.id, on: app.db))
            #expect(saved.progress == initial.progress)
            #expect(saved.leaseUntil == 0)
            #expect(try await PublishedDecreeRecord.query(on: app.db).count() == 0)
            let ledger = try #require(try await ResearchBudgetRecord.query(on: app.db).first())
            #expect(ledger.ledger.modelCallsToday == 3)
            #expect(ledger.ledger.searchesToday == 1)

            let resumed = try #require(try await worker(app, at: 760, failedAttempts: 2)())
            #expect(resumed.previousStepCount == initial.progress.steps.count)
            #expect(resumed.progress.isComplete)
            #expect(try await InvestigationIncidentRecord.query(on: app.db).count() == 2)
            let register = try await app.testing().sendRequest(.GET, "/decrees")
            #expect(register.body.string.contains("MUA-DEC-42"))
            for text in ["http_429", "unknownCitation", "Private draft", "Private rationale"] {
                #expect(!register.body.string.contains(text))
            }
        }
    }
}

extension FluentWinningCaseQueue {
    /// Exercise just the durable handoff, without running a planner.
    func prepareNext() async throws -> WinningCase? {
        guard let claim = try await claimNext() else { return nil }
        return try await prepare(claim)
    }
}

extension WinningCaseTests {
    @Test func delayedFailureCannotParkANewerClaimOrALiveWorker() async throws {
        try await withApp(configure: prepare) { app in
            try await open(app)
            let first = FluentWinningCaseQueue(database: app.db, now: { 160 })
            let old = try #require(try await first.claimNext())
            let next = FluentWinningCaseQueue(database: app.db, now: { 460 })
            let current = try #require(try await next.claimNext())
            try await first.suspend(old, reason: .invalidRecord)
            #expect(try await first.prepare(old) == nil)
            let item = try #require(try await next.prepare(current))
            let store = FluentInvestigationStore(database: app.db, now: { 460 })
            let session = try await store.acquire(item.seed)
            try await next.suspend(current, reason: .allowance)
            let row = try #require(try await ConsultationSchedule.find(42, on: app.db))
            #expect(row.suspension == nil && row.nextAttempt == 760)
            try await store.release(session)
            #expect(try await worker(app, at: 760)()?.progress.isComplete == true)
        }
    }

    @Test func cancellationStillStopsTheWakeAndPreservesTheCase() async throws {
        try await withApp(configure: prepare) { app in
            try await open(app)
            let queue = FluentWinningCaseQueue(database: app.db, now: { 160 })
            let run = RunDueInvestigation(queue: queue) { _ in throw CancellationError() }
            await #expect(throws: CancellationError.self) { try await run(scheduled: true) }
            let row = try #require(try await ConsultationSchedule.find(42, on: app.db))
            #expect(row.suspension == nil && row.nextAttempt == 460)
            #expect(try await worker(app, at: 460)()?.progress.isComplete == true)
        }
    }
}
