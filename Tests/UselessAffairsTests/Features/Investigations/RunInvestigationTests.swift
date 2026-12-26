import Testing
@testable import UselessAffairs

struct RunInvestigationTests {
    private struct ConstantPlanner: InvestigationPlanner {
        let action: InvestigationAction

        func nextAction(for question: String, evidence: HyphenRanking?) async throws -> InvestigationAction {
            action
        }
    }

    @Test func samplePreservesTiesAndActionOrder() async throws {
        let run = RunInvestigation(planner: OfflineInvestigationPlanner(), stepLimit: 2)
        let report = try await run(.sample)
        #expect(report.actions == [.countHyphens, .conclude])
        #expect(report.ranking == HyphenRanking(leaders: ["West-on-Alder", "Upper-Ash-Vale"], maximum: 2))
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

    @Test func emptyInputCannotProduceAVerdict() async {
        // A premature conclusion would produce a different error if the planner ran.
        let run = RunInvestigation(planner: ConstantPlanner(action: .conclude), stepLimit: 2)
        let empty = Investigation(question: "Test", source: "Empty sample", names: [])
        await #expect(throws: InvestigationError.noObservations) {
            try await run(empty)
        }
    }

    @Test(arguments: [InvestigationAction.conclude, .countHyphens])
    func rejectsPrematureConclusionAndRepeatedCalculation(_ action: InvestigationAction) async {
        let run = RunInvestigation(planner: ConstantPlanner(action: action), stepLimit: 2)
        await #expect(throws: InvestigationError.invalidAction(action)) {
            try await run(.sample)
        }
    }

    @Test func aToolResultAloneDoesNotCompleteTheCase() async {
        let run = RunInvestigation(planner: OfflineInvestigationPlanner(), stepLimit: 1)
        await #expect(throws: InvestigationError.stepLimitReached) {
            try await run(.sample)
        }
    }
}
