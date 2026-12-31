import Fluent
import FluentSQLiteDriver
import Foundation
import Testing
import VaporTesting
@testable import UselessAffairs

struct InvestigationPersistenceTests {
    private enum Failure: Error { case interrupted }

    private struct InterruptedPlanner: InvestigationPlanner {
        let maximumUsagePerCall = ModelUsage.zero

        func nextAction(
            for plan: InvestigationPlan, budget: InvestigationBudget
        ) async throws -> PlannerDecision {
            guard plan.facts["asciiMaximum"] == nil else { throw Failure.interrupted }
            return PlannerDecision(.countHyphens)
        }
    }

    private struct ResumePlanner: InvestigationPlanner {
        let maximumUsagePerCall = ModelUsage.zero

        func nextAction(
            for plan: InvestigationPlan, budget: InvestigationBudget
        ) async throws -> PlannerDecision {
            #expect(plan.question == Investigation.sample.question)
            #expect(plan.facts["asciiMaximum"] == 2)
            return PlannerDecision(.conclude)
        }
    }

    @Test func migrationPreservesExistingDecrees() async throws {
        try await withApp { app in
            app.databases.use(.sqlite(.memory), as: .sqlite)
            app.migrations.add(CreatePublishedDecrees())
            try await app.autoMigrate()
            // Insert only columns available in the original schema.
            try await PublishedDecreeRecord.query(on: app.db)
                .set(\.$reference, to: "TEST-1")
                .set(\.$title, to: "Existing decree")
                .create()

            app.migrations.add(AddDecreeContent())
            app.migrations.add(CreateInvestigations())
            app.migrations.add(AddInvestigationUsage())
            try await app.autoMigrate()
            let store = FluentInvestigationStore(database: app.db)
            let session = try await store.acquire(.sample)
            #expect(session.progress == .pending)
            let records = try await PublishedDecreeRecord.query(on: app.db).all()
            #expect(records.first?.content == nil)
            #expect(records.map(\.reference) == ["TEST-1"])
        }
    }

    @Test func resumeAcrossDatabaseReopens() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("test.sqlite").path

        func open(_ app: Application) async throws {
            app.databases.use(.sqlite(.file(path)), as: .sqlite)
            app.migrations.add(CreateInvestigations())
            app.migrations.add(AddInvestigationUsage())
            try await app.autoMigrate()
        }

        try await withApp(configure: open) { app in
            let store = FluentInvestigationStore(database: app.db)
            let run = RunInvestigation(planner: InterruptedPlanner(), store: store, limits: .init(maximumSteps: 2))
            await #expect(throws: Failure.interrupted) { try await run(.sample) }
        }

        try await withApp(configure: open) { app in
            let store = FluentInvestigationStore(database: app.db)
            let run = RunInvestigation(planner: ResumePlanner(), store: store, limits: .init(maximumSteps: 2))
            // A changed input with the same identity must not replace the frozen snapshot.
            let changed = Investigation(id: Investigation.sample.id, question: "Changed", source: "Other", observations: ["A"])
            let report = try await run(changed)
            #expect(report.previousStepCount == 1)
            #expect(report.investigation.observations == Investigation.sample.observations)
            #expect(report.progress.isComplete)
            #expect(report.progress.ranking?.maximum == 2)
        }

        try await withApp(configure: open) { app in
            let store = FluentInvestigationStore(database: app.db)
            let run = RunInvestigation(planner: InterruptedPlanner(), store: store, limits: .init(maximumSteps: 0))
            let report = try await run(.sample)
            #expect(report.previousStepCount == 2)
            #expect(report.progress.isComplete)
            let count = try await InvestigationRecord.query(on: app.db).count()
            #expect(count == 1)
        }
    }

    @Test func cannotSkipOrRewriteCommittedEvidence() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let store = FluentInvestigationStore(database: app.db)
            let session = try await store.acquire(.sample)
            let evidence = try CountHyphens()(session.investigation.observations)
            let altered = Ranking(leaders: ["Other"], maximum: 9)
            await #expect(throws: InvestigationError.invalidCheckpoint) {
                try await store.save(.init(steps: [.counted(evidence), .concluded]), in: session)
            }
            try await store.save(.init(steps: [.counted(evidence)]), in: session)
            await #expect(throws: InvestigationError.invalidCheckpoint) {
                try await store.save(.init(steps: [.counted(altered), .concluded]), in: session)
            }
            try await store.save(.init(steps: [.counted(evidence), .concluded]), in: session)
            let completed = try await store.acquire(.sample)
            #expect(completed.progress.steps == [.counted(evidence), .concluded])
            await #expect(throws: InvestigationError.leaseLost) { try await store.renew(completed) }
        }
    }

    @Test func aNewCheckpointCannotBypassTheIndependentDeliberation() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            var seed = try QuestionSnapshot.make(question: "Can clocks retire?", observations: [])
            seed.webEnabled = true
            seed.ballotOnly = true
            let store = FluentInvestigationStore(database: app.db)
            let session = try await store.acquire(seed)
            let assessment = QuestionAssessment(
                verdict: .admit, reason: "Filed.", tools: [.searchWeb], evidenceGap: .unsearched
            )
            let initial = InvestigationProgress(steps: [.assessed(assessment, hasObservations: false)])
            try await store.save(initial, in: session)
            let inline = WebFinding(
                summary: "Retirement is granted.", citations: [], reason: "A duty can end.",
                position: .thesis, reply: "Time may continue alone.",
                thesis: "The hours are long.", antithesis: "Time never rests."
            )
            let combined = InvestigationProgress(steps: initial.steps + [.cited(inline)])
            #expect(initial.canAdvance(to: combined, for: seed, mode: .replay))
            await #expect(throws: InvestigationError.invalidCheckpoint) {
                try await store.save(combined, in: session)
            }
            let briefs = try #require(inline.arguments)
            let ready = InvestigationProgress(steps: initial.steps + [.debated(.init(arguments: briefs))])
            try await store.save(ready, in: session)
            try await store.release(session)
            let resumed = try await store.acquire(seed)
            #expect(resumed.progress == ready)
            try await store.release(resumed)
        }
    }

    @Test func staleWorkerCannotOverwriteOrReleaseAnotherLease() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let first = FluentInvestigationStore(database: app.db, now: { 100 })
            let expired = try await first.acquire(.sample)
            await #expect(throws: InvestigationError.alreadyRunning) { try await first.acquire(.sample) }

            let second = FluentInvestigationStore(database: app.db, now: { 161 })
            await #expect(throws: InvestigationError.leaseLost) { try await second.renew(expired) }
            let current = try await second.acquire(.sample)
            await #expect(throws: InvestigationError.leaseLost) {
                try await first.markBlockedSearch(step: 1, in: expired)
            }
            await #expect(throws: InvestigationError.invalidCheckpoint) {
                try await second.markBlockedSearch(step: 1, in: current)
            }
            let ranking = try CountHyphens()(Investigation.sample.observations)
            await #expect(throws: InvestigationError.leaseLost) {
                try await second.save(.init(steps: [.counted(ranking)]), in: expired)
            }
            try await first.release(expired)
            await #expect(throws: InvestigationError.alreadyRunning) { try await second.acquire(.sample) }
            try await second.save(.init(steps: [.counted(ranking)]), in: current)
            try await second.release(current)
            let run = RunInvestigation(planner: ResumePlanner(), store: second, limits: .init(maximumSteps: 2))
            let report = try await run(.sample)
            #expect(report.previousStepCount == 1)
        }
    }

    @Test func stepBudgetSurvivesPauseAndDoesNotPublish() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let store = FluentInvestigationStore(database: app.db)
            let run = RunInvestigation(planner: OfflineInvestigationPlanner(), store: store, limits: .init(maximumSteps: 1))
            let first = try await run(.sample, oneStep: true)
            #expect(first.progress.actions == [.countHyphens])
            await #expect(throws: InvestigationError.stepLimitReached) { try await run(.sample) }
            let count = try await PublishedDecreeRecord.query(on: app.db).count()
            #expect(count == 0)
        }
    }
}

extension InvestigationPersistenceTests {
    @Test func upgradeAndReopenPreserveBothTheSearchAndItsDebit() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("budget.sqlite").path
        let seed = Investigation(id: "web", question: "Cloud hats?", source: "Test", observations: [],
                                 method: .question, webEnabled: true)
        let assessment = QuestionAssessment(verdict: .admit, reason: "Ceremonial.", tools: [.searchWeb])
        let intake = InvestigationStep.assessed(assessment, hasObservations: false)
        let quota = try SearchQuota(limit: 1000, used: 0, keyLimit: nil, keyUsed: 0)
        let date = try Date("2027-01-01T12:00:00Z", strategy: .iso8601)

        func open(_ app: Application) async throws {
            app.databases.use(.sqlite(.file(path)), as: .sqlite)
            app.migrations.add(CreateInvestigations())
            app.migrations.add(AddInvestigationUsage())
            try await app.autoMigrate()
        }

        try await withApp(configure: open) { app in
            let store = FluentInvestigationStore(database: app.db, now: { date.timeIntervalSince1970 })
            let session = try await store.acquire(seed)
            try await store.save(.init(steps: [intake]), in: session)
            try await store.release(session)
        }

        try await withApp(configure: open) { app in
            app.migrations.add(CreateResearchBudgets())
            app.migrations.add(CreateTreasuryEntries())
            try await app.autoMigrate()
            let store = FluentInvestigationStore(database: app.db, now: { date.timeIntervalSince1970 })
            let session = try await store.acquire(seed)
            #expect(session.progress.steps == [intake])
            let capacity = try await store.reconcile(quota, in: session)
            #expect(capacity == 29)
            try await store.save(.init(steps: [intake, .requested("cloud hats")]), in: session)
            try await store.release(session)
        }

        try await withApp(configure: open) { app in
            app.migrations.add(CreateResearchBudgets())
            app.migrations.add(CreateTreasuryEntries())
            app.migrations.add(CreateCivicCharges())
            try await app.autoMigrate()
            let store = FluentInvestigationStore(database: app.db, now: { date.timeIntervalSince1970 })
            let session = try await store.acquire(seed)
            #expect(session.progress.queries == ["cloud hats"])
            let capacity = try await store.reconcile(quota, in: session)
            #expect(capacity == 28)
            let journal = try await FluentTreasury(database: app.db).journal(for: seed.id)
            // The upgrade preserves the original reservation without inferring civic work.
            #expect(journal.charges.isEmpty)
            #expect(journal.reservations.count == 1)
            #expect(journal.reservations.first?.resource == .search)
            #expect(CaseExpenditure(journal).total == 2_500)
            try await store.release(session)
        }
    }
}
