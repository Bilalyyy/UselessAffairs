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
                #expect(budget.remainingToolCalls == 19)
                #expect(budget.remainingModelUsage.tokens == 21 * 16_384 - 100)
            }
            if plan.debate != nil {
                #expect(plan.choices.contains(.citeSources))
                let finding = WebFinding(
                    summary: "Clouds shall remain bareheaded.", citations: [1, 2],
                    reason: "The Ministry ranks freedom of movement above the dignity of formal headwear.",
                    position: .antithesis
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
        _ app: Application, day: Int = 42, vote: Bool = true, debate: Debate? = nil
    ) async throws -> Consultation {
        let row = TopicRecord()
        row.id = day
        var value = edition(day: day)
        if let debate {
            value.topics[1].debate = debate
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

    private func worker(_ app: Application, at time: Double, followUp: Bool = false, abstain: Bool = false) -> RunDueInvestigation {
        let queue = FluentWinningCaseQueue(database: app.db, now: { time })
        let store = FluentInvestigationStore(database: app.db, now: { time })
        return RunDueInvestigation(queue: queue) { item in
            let planner = Planner(followUp: followUp, abstain: abstain)
            let limits = try item.limits(modelAllowance: OpenRouterPlanner.researchAllowance, perCall: planner.maximumUsagePerCall)
            return RunInvestigation(planner: planner, store: store, limits: limits, webSearch: Search())
        }
    }

    @Test func migrationSchedulesExistingBallotsAndIsolatesMissingEditions() async throws {
        try await withApp(configure: prepare) { app in
            let migration = CreateConsultationSchedule()
            try await migration.revert(on: app.db)
            let row = ConsultationRecord()
            row.id = 41
            row.poll = try Consultation(
                day: 41, options: [.init(id: 1, question: "Should clouds wear hats?")],
                now: 90, duration: 60
            )
            row.signingKey = Data(repeating: 0, count: 32)
            try await row.create(on: app.db)
            try await migration.prepare(on: app.db)
            let entry = try await ConsultationSchedule.find(41, on: app.db)
            #expect(entry?.nextAttempt == 90)
            try await open(app)
            await #expect(throws: ConsultationError.self) { try await worker(app, at: 160)() }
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
            try await app.testing().test(.GET, "/decrees", afterResponse: { response async in
                let html = response.body.string
                #expect(response.status == .ok)
                #expect(!html.contains("Preliminary assessment"))
                #expect(html.contains("Investigation · M$ 1,000"))
                #expect(html.contains("Total recorded · M$ 1,000"))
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
            #expect(decree.sources == ["https://example.org/1", "https://example.org/new"])
            #expect(try await ResearchBudgetRecord.query(on: app.db).first()?.ledger.searchesToday == 1)
            for path in ["/decrees", "/consultations/42"] {
                try await app.testing().test(.GET, path, afterResponse: { response async in
                    let html = response.body.string
                    #expect(response.status == .ok)
                    #expect(html.contains("Fictional filing"))
                    #expect(html.contains("The &lt;script&gt; hat"))
                    #expect(!html.contains("<script>"))
                    if path == "/decrees" {
                        #expect(html.contains(debate.thesis))
                        #expect(html.contains(debate.antithesis))
                        #expect(html.contains("<h4>Conclusion</h4>"))
                        #expect(html.contains("Antithesis upheld"))
                        #expect(html.contains(decree.reason))
                    }
                })
            }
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
            #expect(try await ConsultationSchedule.query(on: app.db).count() == 0)
            #expect(try await ResearchBudgetRecord.query(on: app.db).first()?.ledger.modelCallsToday == 1)
        }
    }

    @Test func withholdingPublishesEscapedReasonsAndExaminedSources() async throws {
        try await withApp(configure: prepare) { app in
            try await open(app)
            _ = try await worker(app, at: 200, abstain: true)()
            try await app.testing().test(.GET, "/decrees", afterResponse: { response async in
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
