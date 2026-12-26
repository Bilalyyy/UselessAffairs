import Fluent
import FluentSQLiteDriver
import Testing
import VaporTesting
@testable import UselessAffairs

struct RunInvestigationTests {
    private struct ConstantPlanner: InvestigationPlanner {
        let action: InvestigationAction

        let maximumUsagePerCall = ModelUsage.zero

        func nextAction(
            for question: String, evidence: HyphenRanking?, budget: InvestigationBudget
        ) async throws -> PlannerDecision {
            PlannerDecision(action)
        }
    }

    private func withStore(_ test: (FluentInvestigationStore) async throws -> Void) async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            try await test(FluentInvestigationStore(database: app.db))
        }
    }

    @Test func samplePreservesTiesAndActionOrder() async throws {
        try await withStore { store in
            let run = RunInvestigation(planner: OfflineInvestigationPlanner(), store: store, limits: .init(maximumSteps: 2))
            let report = try await run(.sample)
            #expect(report.progress.actions == [.countHyphens, .conclude])
            #expect(report.progress.ranking == HyphenRanking(leaders: ["West-on-Alder", "Upper-Ash-Vale"], maximum: 2))
        }
    }

    @Test func higherCountReplacesEarlierTie() throws {
        let ranking = try CountHyphens()(["A-B", "C-D", "E-F-G", "H"])
        #expect(ranking == HyphenRanking(leaders: ["E-F-G"], maximum: 2))
    }

    @Test func cancelledCalculationStopsBeforeReturningEvidence() async {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try CountHyphens()(["A-B"])
        }
        await #expect(throws: CancellationError.self) {
            try await task.value
        }
    }

    @Test func otherDashesDoNotCount() throws {
        let names = ["A–B", "A—B", "AB"]
        #expect(try CountHyphens()(names) == HyphenRanking(leaders: names, maximum: 0))
    }

    @Test func emptyInputCannotProduceAVerdict() async throws {
        try await withStore { store in
            // A premature conclusion would produce a different error if the planner ran.
            let run = RunInvestigation(planner: ConstantPlanner(action: .conclude), store: store, limits: .init(maximumSteps: 2))
            let empty = Investigation(id: "empty", question: "Test", source: "Empty sample", names: [])
            await #expect(throws: InvestigationError.noObservations) {
                try await run(empty)
            }
        }
    }

    @Test(arguments: [InvestigationAction.conclude, .countHyphens])
    func rejectsPrematureConclusionAndRepeatedCalculation(_ action: InvestigationAction) async throws {
        try await withStore { store in
            let run = RunInvestigation(planner: ConstantPlanner(action: action), store: store, limits: .init(maximumSteps: 2))
            await #expect(throws: InvestigationError.invalidAction(action)) {
                try await run(.sample)
            }
        }
    }

    @Test func aToolResultAloneDoesNotCompleteTheCase() async throws {
        try await withStore { store in
            let run = RunInvestigation(planner: OfflineInvestigationPlanner(), store: store, limits: .init(maximumSteps: 1))
            await #expect(throws: InvestigationError.stepLimitReached) {
                try await run(.sample)
            }
        }
    }
}
