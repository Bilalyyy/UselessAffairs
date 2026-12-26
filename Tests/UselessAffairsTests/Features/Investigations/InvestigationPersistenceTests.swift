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
            for question: String, evidence: HyphenRanking?, budget: InvestigationBudget
        ) async throws -> PlannerDecision {
            guard evidence == nil else { throw Failure.interrupted }
            return PlannerDecision(.countHyphens)
        }
    }

    private struct ResumePlanner: InvestigationPlanner {
        let maximumUsagePerCall = ModelUsage.zero

        func nextAction(
            for question: String, evidence: HyphenRanking?, budget: InvestigationBudget
        ) async throws -> PlannerDecision {
            #expect(question == Investigation.sample.question)
            #expect(evidence?.maximum == 2)
            return PlannerDecision(.conclude)
        }
    }

    @Test func migrationPreservesExistingDecrees() async throws {
        try await withApp { app in
            app.databases.use(.sqlite(.memory), as: .sqlite)
            app.migrations.add(CreatePublishedDecrees())
            try await app.autoMigrate()
            let decree = PublishedDecreeRecord()
            decree.reference = "TEST-1"
            decree.title = "Existing decree"
            try await decree.create(on: app.db)

            app.migrations.add(CreateInvestigations())
            app.migrations.add(AddInvestigationUsage())
            try await app.autoMigrate()
            let store = FluentInvestigationStore(database: app.db)
            let session = try await store.acquire(.sample)
            #expect(session.progress == .pending)
            let records = try await PublishedDecreeRecord.query(on: app.db).all()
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
            let changed = Investigation(id: Investigation.sample.id, question: "Changed", source: "Other", names: ["A"])
            let report = try await run(changed)
            #expect(report.previousStepCount == 1)
            #expect(report.investigation.names == Investigation.sample.names)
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
            let evidence = try CountHyphens()(session.investigation.names)
            let altered = HyphenRanking(leaders: ["Other"], maximum: 9)
            await #expect(throws: InvestigationError.invalidCheckpoint) {
                try await store.save(.completed(evidence), in: session)
            }
            try await store.save(.counted(evidence), in: session)
            await #expect(throws: InvestigationError.invalidCheckpoint) {
                try await store.save(.completed(altered), in: session)
            }
            try await store.save(.completed(evidence), in: session)
            let completed = try await store.acquire(.sample)
            #expect(completed.progress == .completed(evidence))
            await #expect(throws: InvestigationError.leaseLost) { try await store.renew(completed) }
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
            let ranking = try CountHyphens()(Investigation.sample.names)
            await #expect(throws: InvestigationError.leaseLost) {
                try await second.save(.counted(ranking), in: expired)
            }
            try await first.release(expired)
            await #expect(throws: InvestigationError.alreadyRunning) { try await second.acquire(.sample) }
            try await second.save(.counted(ranking), in: current)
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
