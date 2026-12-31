import Fluent
import Testing
import VaporTesting
@testable import UselessAffairs

// These integration probes exercise real deadlines and SQLite heartbeats.
// Avoid contending with other timed probes while preserving parallelism elsewhere.
@Suite(.serialized)
struct InvestigationBudgetTests {
    private actor Probe: InvestigationPlanner {
        let maximumUsagePerCall: ModelUsage
        let usage: ModelUsage
        let delay: Duration
        private(set) var budgets: [InvestigationBudget] = []
        private(set) var cancelled = false

        init(allowance: ModelUsage = .zero, usage: ModelUsage = .zero, delay: Duration = .zero) {
            maximumUsagePerCall = allowance
            self.usage = usage
            self.delay = delay
        }

        func nextAction(
            for plan: InvestigationPlan, budget: InvestigationBudget
        ) async throws -> PlannerDecision {
            budgets.append(budget)
            do {
                try await Task.sleep(for: delay)
            } catch {
                cancelled = true
                throw error
            }
            return PlannerDecision(plan.facts["asciiMaximum"] == nil ? .countHyphens : .conclude, usage: usage)
        }
    }

    private struct Unavailable: InvestigationPlanner {
        let status: Int
        let maximumUsagePerCall = ModelUsage(tokens: 100, microUSD: 0)

        func nextAction(for plan: InvestigationPlan, budget: InvestigationBudget) async throws -> PlannerDecision {
            throw ConnectorError.gatewayStatus(status)
        }
    }

    @Test func fallbackKeepsDebitsAndDoesNotRetryFailedModelsAtEveryStep() async throws {
        try await withApp(configure: prepare) { app in
            let store = FluentInvestigationStore(database: app.db)
            let backup = Probe(allowance: .init(tokens: 100, microUSD: 0), usage: .init(tokens: 20, microUSD: 0))
            let run = RunInvestigation(
                planner: Unavailable(status: 429), store: store,
                limits: .init(maximumModelUsage: .init(tokens: 320, microUSD: 0)),
                fallbackPlanners: [Unavailable(status: 503), backup]
            )
            let report = try await run(.sample)
            #expect(report.progress.actions == [.countHyphens, .conclude])
            #expect(await backup.budgets.map { $0.remainingModelUsage.tokens } == [120, 100])
            #expect(try await store.acquire(.sample).modelUsage.tokens == 240)
            let journal = try await FluentTreasury(database: app.db).journal(for: Investigation.sample.id)
            #expect(journal.reservations.allSatisfy { $0.resource == .deliberation })
            #expect(CaseExpenditure(journal).total == 4_000)
            #expect(try await ResearchBudgetRecord.query(on: app.db).first()?.ledger.modelCallsToday == 4)
        }
    }

    @Test(arguments: [401, 402, 403, 429])
    func fallbackCannotBypassAuthorizationOrExhaustedBudget(status: Int) async throws {
        try await withApp(configure: prepare) { app in
            let store = FluentInvestigationStore(database: app.db)
            let cap = ModelUsage(tokens: status == 429 ? 100 : 300, microUSD: 0)
            let backup = Probe(allowance: .init(tokens: 100, microUSD: 0))
            let run = RunInvestigation(
                planner: Unavailable(status: status), store: store,
                limits: .init(maximumModelUsage: cap), fallbackPlanners: [backup]
            )
            if status == 429 {
                await #expect(throws: InvestigationError.caseBudgetExceeded) { try await run(.sample) }
            } else {
                await #expect(throws: ConnectorError.gatewayStatus(status)) { try await run(.sample) }
            }
            #expect(await backup.budgets.isEmpty)
            let saved = try await store.acquire(.sample)
            #expect(saved.progress == .pending)
        }
    }

    private func prepare(_ app: Application) async throws {
        try await configure(app)
        try await app.autoMigrate()
    }

    @Test func aBallotNeedsCapacityForBothBriefsAndRulingBeforeAnyDebit() async throws {
        try await withApp(configure: prepare) { app in
            var seed = try QuestionSnapshot.make(question: "May clocks retire?", observations: [])
            seed.webEnabled = true
            seed.ballotOnly = true
            let store = FluentInvestigationStore(database: app.db)
            let session = try await store.acquire(seed)
            let assessment = QuestionAssessment(
                verdict: .admit, reason: "Filed.", tools: [.searchWeb], evidenceGap: .unsearched
            )
            let progress = InvestigationProgress(steps: [.assessed(assessment, hasObservations: false)])
            try await store.save(progress, in: session)
            try await store.release(session)

            let planner = Probe(allowance: .init(tokens: 100, microUSD: 0))
            let run = RunInvestigation(
                planner: planner, store: store,
                limits: .init(maximumModelUsage: .init(tokens: 199, microUSD: 0))
            )
            await #expect(throws: InvestigationError.caseBudgetExceeded) { try await run(seed) }
            #expect(await planner.budgets.isEmpty)
            #expect(try await ResearchBudgetRecord.query(on: app.db).count() == 0)
            let saved = try await store.acquire(seed)
            #expect(saved.modelUsage == .zero)
            #expect(saved.progress == progress)
            try await store.release(saved)
        }
    }

    @Test func finishesWithUnusedCapacityAndRefreshesBudget() async throws {
        try await withApp(configure: prepare) { app in
            let planner = Probe(
                allowance: ModelUsage(tokens: 500, microUSD: 100),
                usage: ModelUsage(tokens: 120, microUSD: 30)
            )
            let store = FluentInvestigationStore(database: app.db)
            let limits = InvestigationLimits(
                maximumSteps: 10, maximumModelUsage: ModelUsage(tokens: 1000, microUSD: 200)
            )
            let run = RunInvestigation(planner: planner, store: store, limits: limits)
            let report = try await run(.sample)
            #expect(report.progress.isComplete)
            let budgets = await planner.budgets
            try #require(budgets.count == 2)
            #expect(budgets.map(\.remainingSteps) == [10, 9])
            #expect(budgets.map(\.remainingToolCalls) == [3, 2])
            #expect(budgets[0].maximumCallDuration == .seconds(300))
            #expect(budgets[1].remainingExecutionDuration < budgets[0].remainingExecutionDuration)
            #expect(budgets[1].remainingModelUsage == ModelUsage(tokens: 880, microUSD: 170))
            let saved = try await store.acquire(.sample)
            #expect(saved.modelUsage == ModelUsage(tokens: 240, microUSD: 60))
        }
    }

    @Test(arguments: [ModelUsage(tokens: 199, microUSD: 20), ModelUsage(tokens: 200, microUSD: 19)])
    func cumulativeLimitsRejectUnaffordableCallAfterResume(cap: ModelUsage) async throws {
        try await withApp(configure: prepare) { app in
            let cost = ModelUsage(tokens: 100, microUSD: 10)
            let planner = Probe(allowance: cost, usage: cost)
            let store = FluentInvestigationStore(database: app.db)
            let run = RunInvestigation(planner: planner, store: store, limits: .init(maximumModelUsage: cap))
            _ = try await run(.sample, oneStep: true)
            await #expect(throws: InvestigationError.caseBudgetExceeded) { try await run(.sample) }
            #expect(await planner.budgets.count == 1)
        }
    }

    @Test func zeroToolBudgetStopsBeforePlanning() async throws {
        try await withApp(configure: prepare) { app in
            let planner = Probe()
            let store = FluentInvestigationStore(database: app.db)
            let run = RunInvestigation(planner: planner, store: store, limits: .init(maximumToolCalls: 0))
            await #expect(throws: InvestigationError.toolLimitReached) { try await run(.sample) }
            #expect(await planner.budgets.isEmpty)
        }
    }

    @Test(arguments: [true, false])
    func shorterDeadlineCancelsPlannerAndKeepsReservation(executionFirst: Bool) async throws {
        try await withApp(configure: prepare) { app in
            let cost = ModelUsage(tokens: 100, microUSD: 10)
            let planner = Probe(allowance: cost, delay: .seconds(5))
            let store = FluentInvestigationStore(database: app.db)
            // The execution clock includes SQLite acquisition and reservation.
            // Allow those to finish under parallel test load so the timeout
            // exercises cancellation of the running probe in both cases.
            let shorter: Duration = executionFirst ? .seconds(1) : .milliseconds(200)
            let limits = InvestigationLimits(
                maximumExecutionDuration: executionFirst ? shorter : .seconds(2),
                maximumPlannerDuration: executionFirst ? .seconds(2) : shorter,
                maximumModelUsage: cost
            )
            let run = RunInvestigation(planner: planner, store: store, limits: limits)
            let expected = executionFirst ? InvestigationError.executionTimedOut : .plannerTimedOut
            await #expect(throws: expected) { try await run(.sample) }
            #expect(await planner.cancelled)
            let budget = try #require(await planner.budgets.first)
            #expect(budget.maximumCallDuration <= shorter)
            let saved = try await store.acquire(.sample)
            #expect(saved.modelUsage == cost)
            #expect(saved.progress == .pending)
        }
    }

    @Test func timeoutPreservesEarlierCheckpoint() async throws {
        try await withApp(configure: prepare) { app in
            let store = FluentInvestigationStore(database: app.db)
            let normal = RunInvestigation(planner: OfflineInvestigationPlanner(), store: store, limits: .init())
            let first = try await normal(.sample, oneStep: true)
            let slow = RunInvestigation(
                planner: Probe(delay: .seconds(5)), store: store,
                limits: .init(maximumPlannerDuration: .milliseconds(100))
            )
            await #expect(throws: InvestigationError.plannerTimedOut) { try await slow(.sample) }
            let resumed = try await normal(.sample)
            #expect(resumed.previousStepCount == 1)
            #expect(resumed.progress.isComplete)
            #expect(resumed.progress.ranking == first.progress.ranking)
        }
    }

    @Test func rejectsUsageAboveReservationBeforeExecutingTool() async throws {
        try await withApp(configure: prepare) { app in
            let store = FluentInvestigationStore(database: app.db)
            let planner = Probe(usage: ModelUsage(tokens: 1, microUSD: 0))
            let run = RunInvestigation(planner: planner, store: store, limits: .init())
            await #expect(throws: InvestigationError.modelBudgetExceeded) { try await run(.sample) }
            let session = try await store.acquire(.sample)
            #expect(session.progress == .pending)
        }
    }

    @Test func slowPlannerOutlivesInitialLease() async throws {
        try await withApp(configure: prepare) { app in
            let store = FluentInvestigationStore(database: app.db, leaseDuration: 0.6)
            let planner = Probe(delay: .milliseconds(850))
            let run = RunInvestigation(planner: planner, store: store, limits: .init())
            let report = try await run(.sample, oneStep: true)
            #expect(report.progress.actions == [.countHyphens])
            let resumed = try await store.acquire(.sample)
            #expect(resumed.progress == report.progress)
        }
    }

    @Test func lostLeaseCancelsPlannerAndProtectsNewOwner() async throws {
        try await withApp(configure: prepare) { app in
            let store = FluentInvestigationStore(database: app.db, leaseDuration: 0.6, now: { 100 })
            let replacement = FluentInvestigationStore(database: app.db, now: { 200 })
            let planner = Probe(delay: .seconds(5))
            let run = RunInvestigation(planner: planner, store: store, limits: .init())
            async let result = run(.sample)
            let deadline = ContinuousClock.now.advanced(by: .seconds(2))
            while await planner.budgets.isEmpty && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(5))
            }
            let newOwner = try await replacement.acquire(.sample)
            do {
                _ = try await result
                Issue.record("The stale worker completed the case")
            } catch {
                #expect(error as? InvestigationError == .leaseLost)
            }
            #expect(await planner.cancelled)
            #expect(newOwner.progress == .pending)
            await #expect(throws: InvestigationError.alreadyRunning) { try await replacement.acquire(.sample) }
        }
    }
}
