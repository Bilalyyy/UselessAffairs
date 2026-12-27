import AsyncHTTPClient
import Fluent
import Foundation
import NIOHTTP1
import Testing
import VaporTesting
@testable import UselessAffairs

struct WebResearchTests {
    static let usage = Data(#"{"account":{"plan_limit":1000,"plan_usage":0},"key":{"limit":null,"usage":0}}"#.utf8)

    private let discovery = """
    {"match":"connected","connector":{"provider":"tavily","gateway_base_url":"http://sprite.internal/v1/gateway/tavily/test"}}
    """
    private let seed = Investigation(
        id: "web", question: "Which cloud deserves a ceremonial hat?", source: "Public",
        observations: [], method: .question, webEnabled: true
    )
    private let assessment = QuestionAssessment(verdict: .admit, reason: "Ceremonial only.", tools: [.searchWeb])

    @Test func restrictedSearchUsesOnlyTheInternalGateway() async throws {
        let body = try TavilySearch.requestBody("cloud hats")
        let fields = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(fields["search_depth"] as? String == "basic")
        #expect(fields["max_results"] as? Int == 2)
        #expect(fields["auto_parameters"] as? Bool == false)
        #expect(fields["api_key"] == nil)
        let search = try TavilySearch(discovery: discovery, transport: SpriteTransport { request, timeout in
            #expect(request.url == "http://sprite.internal/v1/gateway/tavily/test/search")
            #expect(request.method == .POST)
            #expect(request.headers.first(name: "Authorization") == nil)
            #expect(timeout == .seconds(15))
            return (200, Data("""
            {"results":[{"url":"https://example.org/a","content":"A   cloud"},
                        {"url":"javascript:alert(1)","content":"Bad link"}]}
            """.utf8))
        })
        let evidence = try await search.search("cloud hats", timeout: .seconds(60))
        #expect(evidence.sources == [.init(url: "https://example.org/a", excerpt: "A cloud")])
        #expect(throws: ConnectorError.connectorUnavailable) {
            try SpriteGateway(discovery: discovery, provider: .openrouter)
        }
    }

    @Test func rejectsDuplicateQueriesAndUnobservedCitations() throws {
        let progress = InvestigationProgress(steps: [
            .assessed(assessment, hasObservations: false), .requested("cloud hats"),
            .received(.init(retrievedAt: Date(), sources: [.init(url: "https://example.org", excerpt: "Clouds")]))
        ])
        for query in ["CLOUD  hats ", "https://example.org", "a@b.com", "x\ny", String(repeating: "a", count: 161)] {
            #expect(!progress.acceptsWebEvidence(.requested(query)))
        }
        for ids in [[], [0], [2], [1, 1]] {
            #expect(!progress.acceptsWebEvidence(.cited(.init(summary: "Clouds", citations: ids, reason: "Observed."))))
        }
        var disabled = seed
        disabled.webEnabled = nil
        let intake = InvestigationProgress(steps: [.assessed(assessment, hasObservations: false)])
        #expect(!InvestigationProgress.pending.canAdvance(to: intake, for: disabled))
        #expect(!seed.allowedActions(in: intake).contains(.citeSources))
    }

    @Test func lostResponseConsumesTheAttemptWithoutReplay() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let store = FluentInvestigationStore(database: app.db)
            let session = try await store.acquire(seed)
            let quota = try SearchQuota(limit: 1000, used: 0, keyLimit: nil, keyUsed: 0)
            _ = try await store.reconcile(quota, in: session)
            let intake = InvestigationStep.assessed(assessment, hasObservations: false)
            try await store.save(.init(steps: [intake]), in: session)
            try await store.save(.init(steps: [intake, .requested("cloud hats")]), in: session)
            try await store.release(session)
            let run = RunInvestigation(planner: OfflineInvestigationPlanner(), store: store, limits: .init(maximumSteps: 6))
            let report = try await run(seed, oneStep: true)
            #expect(report.progress.steps.last == .received(nil))
            #expect(report.progress.queries == ["cloud hats"])
            #expect(report.progress.sources.isEmpty)
        }
    }

    private struct EvidencePlanner: InvestigationPlanner {
        let maximumUsagePerCall = ModelUsage.zero

        func nextAction(for plan: InvestigationPlan, budget: InvestigationBudget) async throws -> PlannerDecision {
            if plan.choices.contains(.assessQuestion) {
                return PlannerDecision(assessment: .init(verdict: .admit, reason: "Ceremonial.", tools: [.searchWeb]))
            }
            if plan.sources.contains(where: { $0.excerpt.contains("Cap cloud") }) {
                return PlannerDecision(finding: .init(summary: "A cap cloud.", citations: [1], reason: "A cap was observed."), usage: .zero)
            }
            if plan.choices.contains(.searchWeb) {
                return PlannerDecision(query: plan.queries.isEmpty ? "cloud hats" : "pileus clouds", usage: .zero)
            }
            return PlannerDecision(withholdingReason: "Evidence is missing.", usage: .zero)
        }
    }

    @Test(arguments: [true, false])
    func evidenceDeterminesWhetherToStopEarlyOrExhaustSearches(found: Bool) async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let store = FluentInvestigationStore(database: app.db)
            let search = try TavilySearch(discovery: discovery, transport: SpriteTransport { request, _ in
                if request.method == .GET { return (200, WebResearchTests.usage) }
                let result = #"{"results":[{"url":"https://example.org/hat","content":"Cap cloud"}]}"#
                return (200, Data((found ? result : #"{"results":[]}"#).utf8))
            })
            let run = RunInvestigation(
                planner: EvidencePlanner(), store: store, limits: .init(maximumSteps: 6), webSearch: search
            )
            let report = try await run(seed)
            #expect(report.progress.isComplete)
            #expect(report.progress.queries.count == (found ? 1 : 2))
            #expect(report.progress.actions.last == (found ? .citeSources : .withhold))
        }
    }

    @Test func failedGatewayCallLeavesADurableReservation() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let store = FluentInvestigationStore(database: app.db)
            let search = try TavilySearch(discovery: discovery, transport: SpriteTransport { request, _ in
                if request.method == .GET { return (200, WebResearchTests.usage) }
                return (429, Data("private".utf8))
            })
            let run = RunInvestigation(
                planner: EvidencePlanner(), store: store, limits: .init(maximumSteps: 6), webSearch: search
            )
            await #expect(throws: ConnectorError.gatewayStatus(429)) { try await run(seed) }
            let recovery = try await run(seed, oneStep: true)
            #expect(recovery.previousStepCount == 2)
            #expect(recovery.progress.steps.last == .received(nil))
            #expect(recovery.progress.queries == ["cloud hats"])
        }
    }

    @Test func gatewayFailuresAreBoundedAndRedacted() async throws {
        for data in [Data("private".utf8), Data(repeating: 1, count: 65_537)] {
            let search = try TavilySearch(discovery: discovery, transport: SpriteTransport { _, _ in (200, data) })
            await #expect(throws: ConnectorError.invalidResponse) {
                try await search.search("cloud hats", timeout: .seconds(1))
            }
        }
    }
}

extension WebResearchTests {
    private struct PersistentPlanner: InvestigationPlanner {
        let maximumUsagePerCall = ModelUsage(tokens: 16_384, microUSD: 0)

        func nextAction(for plan: InvestigationPlan, budget: InvestigationBudget) async throws -> PlannerDecision {
            if plan.choices.contains(.assessQuestion) {
                let assessment = QuestionAssessment(verdict: .admit, reason: "Test", tools: [.searchWeb])
                return PlannerDecision(assessment: assessment, usage: maximumUsagePerCall)
            }
            #expect(plan.facts["remainingSearches"] == 25 - plan.queries.count)
            if plan.choices.contains(.searchWeb) {
                return PlannerDecision(query: "query \(plan.queries.count)", usage: maximumUsagePerCall)
            }
            return PlannerDecision(withholdingReason: "Evidence is missing.", usage: maximumUsagePerCall)
        }
    }

    @Test func twentyFiveSearchesLeaveRoomForTheFinalDecisionAcrossRestarts() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let store = FluentInvestigationStore(database: app.db)
            let search = try TavilySearch(discovery: discovery, transport: SpriteTransport { request, timeout in
                if request.method == .GET {
                    #expect(request.url == "http://sprite.internal/v1/gateway/tavily/test/usage")
                    #expect(request.headers.first(name: "Authorization") == nil)
                    #expect(timeout <= .seconds(10))
                    return (200, Self.usage)
                }
                return (200, Data(#"{"results":[]}"#.utf8))
            })
            let run = RunInvestigation(
                planner: PersistentPlanner(), store: store,
                limits: .init(maximumSteps: 52, maximumToolCalls: 25, maximumModelUsage: OpenRouterPlanner.researchAllowance),
                webSearch: search
            )
            _ = try await run(seed, oneStep: true)
            _ = try await run(seed, oneStep: true)
            let report = try await run(seed)
            #expect(report.previousStepCount == 3)
            #expect(report.progress.queries.count == 25)
            #expect(report.progress.steps.count == 52)
            #expect(report.progress.actions.last == .withhold)
            let ledger = try await ResearchBudgetRecord.query(on: app.db).first()
            #expect(ledger?.ledger.searchesToday == 25)
            #expect(ledger?.ledger.modelCallsToday == 27)
        }
    }

    @Test func depletedQuotaPausesAnEmptyCaseWithoutCallingTheModelAgain() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let store = FluentInvestigationStore(database: app.db)
            let search = try TavilySearch(discovery: discovery, transport: SpriteTransport { request, _ in
                #expect(request.method == .GET)
                return (200, Data(#"{"account":{"plan_limit":1000,"plan_usage":900},"key":{"usage":0}}"#.utf8))
            })
            let run = RunInvestigation(
                planner: PersistentPlanner(), store: store,
                limits: .init(maximumSteps: 52, maximumToolCalls: 25, maximumModelUsage: OpenRouterPlanner.researchAllowance),
                webSearch: search
            )
            await #expect(throws: InvestigationError.searchBudgetExceeded) { try await run(seed) }
            let ledger = try await ResearchBudgetRecord.query(on: app.db).first()
            #expect(ledger?.ledger.modelCallsToday == 1)
            #expect(ledger?.ledger.searchesToday == 0)
        }
    }

    @Test func finalModelReservationCannotStartAnotherSearch() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let store = FluentInvestigationStore(database: app.db)
            let session = try await store.acquire(seed)
            let intake = InvestigationStep.assessed(assessment, hasObservations: false)
            try await store.save(.init(steps: [intake]), in: session)
            try await store.release(session)
            let search = try TavilySearch(discovery: discovery, transport: SpriteTransport { _, _ in
                Issue.record("No Tavily request should be made with only one model reservation left")
                return (500, Data())
            })
            let run = RunInvestigation(
                planner: FinalDecisionPlanner(), store: store,
                limits: .init(maximumSteps: 52, maximumToolCalls: 25, maximumModelUsage: .init(tokens: 100, microUSD: 0)),
                webSearch: search
            )
            let report = try await run(seed)
            #expect(report.progress.actions == [.assessQuestion, .withhold])
        }
    }

    private struct FinalDecisionPlanner: InvestigationPlanner {
        let maximumUsagePerCall = ModelUsage(tokens: 100, microUSD: 0)

        func nextAction(for plan: InvestigationPlan, budget: InvestigationBudget) async throws -> PlannerDecision {
            #expect(plan.choices == [.withhold])
            #expect(plan.facts["remainingSearches"] == 0)
            return PlannerDecision(withholdingReason: "Evidence is missing.", usage: maximumUsagePerCall)
        }
    }

    @Test func unavailableQuotaPreventsSearchWithoutReservingCredit() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let store = FluentInvestigationStore(database: app.db)
            let search = try TavilySearch(discovery: discovery, transport: SpriteTransport { request, _ in
                #expect(request.method == .GET)
                return (429, Data())
            })
            let run = RunInvestigation(planner: EvidencePlanner(), store: store, limits: .init(), webSearch: search)
            await #expect(throws: ConnectorError.gatewayStatus(429)) { try await run(seed) }
            let saved = try await store.acquire(seed)
            #expect(saved.progress.actions == [.assessQuestion])
            let records = try await ResearchBudgetRecord.query(on: app.db).count()
            #expect(records == 0)
        }
    }
}
