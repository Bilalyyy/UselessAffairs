import Fluent
import Foundation
import Testing
import VaporTesting
@testable import UselessAffairs

struct InvestigationAutonomyTests {
    private func prepare(_ app: Application) async throws {
        try await configure(app)
        try await app.autoMigrate()
    }

    private struct FixedPlanner: InvestigationPlanner {
        let action: InvestigationAction
        let maximumUsagePerCall = ModelUsage.zero

        func nextAction(
            for plan: InvestigationPlan, budget: InvestigationBudget
        ) async throws -> PlannerDecision {
            PlannerDecision(action)
        }
    }

    @Test func contestedRankingSurvivesFourSeparateRuns() async throws {
        try await withApp(configure: prepare) { app in
            let store = FluentInvestigationStore(database: app.db)
            let run = RunInvestigation(planner: OfflineInvestigationPlanner(), store: store, limits: .init())
            let expected: [InvestigationAction] = [.inspectNames, .countHyphens, .compareHyphens, .withhold]
            for index in expected.indices {
                let report = try await run(.disputedSample, oneStep: true)
                #expect(report.previousStepCount == index)
                #expect(report.progress.actions == Array(expected.prefix(index + 1)))
            }
            let replay = try await run(.disputedSample)
            #expect(replay.previousStepCount == 4)
            #expect(replay.progress.isComplete)
            #expect(replay.progress.variantNames == 1)
            #expect(replay.progress.leadersChanged == true)
            #expect(replay.progress.ranking?.maximum == 2)
            #expect(replay.progress.comparison?.maximum == 3)
        }
    }

    @Test func cleanReviewSkipsRedundantComparison() async throws {
        try await withApp(configure: prepare) { app in
            var sample = Investigation.sample
            sample.objection = .excludedTypographicHyphens
            let store = FluentInvestigationStore(database: app.db)
            let run = RunInvestigation(planner: OfflineInvestigationPlanner(), store: store, limits: .init())
            let report = try await run(sample)
            #expect(report.progress.variantNames == 0)
            #expect(report.progress.actions == [.inspectNames, .countHyphens, .conclude])
        }
    }

    @Test func stableLeadersAllowConfirmationEvenWhenCountsChange() async throws {
        try await withApp(configure: prepare) { app in
            let sample = Investigation(
                id: "stable", question: "Does the title stand?", source: "Fixture",
                observations: ["North-East‐Vale", "A—B–C", "A−B"], objection: .excludedTypographicHyphens
            )
            let store = FluentInvestigationStore(database: app.db)
            let run = RunInvestigation(planner: OfflineInvestigationPlanner(), store: store, limits: .init())
            let report = try await run(sample)
            #expect(report.progress.ranking?.maximum == 1)
            #expect(report.progress.comparison?.maximum == 2)
            #expect(report.progress.leadersChanged == false)
            #expect(report.progress.actions.last == .conclude)
        }
    }

    @Test func tightBudgetSelectsDirectComparison() async throws {
        try await withApp(configure: prepare) { app in
            let store = FluentInvestigationStore(database: app.db)
            let run = RunInvestigation(
                planner: OfflineInvestigationPlanner(), store: store,
                limits: .init(maximumSteps: 3, maximumToolCalls: 2)
            )
            let report = try await run(.disputedSample)
            #expect(report.progress.actions == [.countHyphens, .compareHyphens, .withhold])
        }
    }

    @Test func cannotIgnoreConflictingEvidenceOrRepeatInspection() async throws {
        try await withApp(configure: prepare) { app in
            let store = FluentInvestigationStore(database: app.db)
            func propose(_ action: InvestigationAction) async throws -> InvestigationReport {
                let run = RunInvestigation(planner: FixedPlanner(action: action), store: store, limits: .init())
                return try await run(.disputedSample, oneStep: true)
            }
            _ = try await propose(.inspectNames)
            await #expect(throws: InvestigationError.invalidAction(.inspectNames)) {
                try await propose(.inspectNames)
            }
            _ = try await propose(.countHyphens)
            _ = try await propose(.compareHyphens)
            await #expect(throws: InvestigationError.invalidAction(.conclude)) {
                try await propose(.conclude)
            }
            let final = try await propose(.withhold)
            #expect(final.previousStepCount == 3)
        }
    }

    @Test func frequencyMissionResumesWithItsOriginalMethodAndRejectsUnrelatedActions() async throws {
        try await withApp(configure: prepare) { app in
            let store = FluentInvestigationStore(database: app.db)
            let wrong = RunInvestigation(planner: FixedPlanner(action: .countHyphens), store: store, limits: .init())
            await #expect(throws: InvestigationError.invalidAction(.countHyphens)) {
                try await wrong(.umbrellas)
            }
            let run = RunInvestigation(planner: OfflineInvestigationPlanner(), store: store, limits: .init())
            let first = try await run(.umbrellas, oneStep: true)
            #expect(first.progress.actions == [.tallyCategories])
            var seed = Investigation.umbrellas
            seed.method = .hyphens
            let resumed = try await run(seed)
            #expect(resumed.investigation.method == .frequency)
            #expect(resumed.previousStepCount == 1)
            #expect(resumed.progress.actions == [.tallyCategories, .conclude])
            #expect(resumed.progress.ranking == Ranking(leaders: ["Thursday"], maximum: 3))
        }
    }

    @Test func frequencyToolWorksAcrossTopicsAndPreservesTies() throws {
        let result = try FrequencyMission().execute(.tallyCategories, on: ["Tea", "Coffee", "Tea", "Coffee"])
        #expect(result == .tallied(Ranking(leaders: ["Coffee", "Tea"], maximum: 2)))
    }

    @Test func readsOriginalCheckpointsWithoutRecomputing() throws {
        let decoder = JSONDecoder()
        let snapshot = Data(#"{"id":"legacy","question":"Q","source":"S","names":["A-B"]}"#.utf8)
        let original = try decoder.decode(Investigation.self, from: snapshot)
        #expect(original.objection == nil)
        for state in ["counted", "completed"] {
            let json = #"{"\#(state)":{"_0":{"leaders":["A-B"],"maximum":1}}}"#
            let progress = try decoder.decode(InvestigationProgress.self, from: Data(json.utf8))
            #expect(progress.ranking?.maximum == 1)
            #expect(progress.isComplete == (state == "completed"))
            #expect(!original.mission.eligibleActions(in: progress).contains(.countHyphens))
            let encoded = try JSONEncoder().encode(progress)
            #expect(try decoder.decode(InvestigationProgress.self, from: encoded) == progress)
        }
    }
}
