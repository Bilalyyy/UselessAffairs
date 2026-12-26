import AsyncHTTPClient
import Fluent
import Foundation
import NIOHTTP1
import Testing
import VaporTesting
@testable import UselessAffairs

struct OpenRouterPlannerTests {
    private static let base = "http://sprite.internal/v1/gateway/openrouter/test"
    private static let model = "example/test-model:free"

    private static func discovery(base: String = base, snippet: String = "") -> String {
        """
        {"match":"connected","connector":{"provider":"openrouter","gateway_base_url":"\(base)","usage_snippet":"\(snippet)"}}
        """
    }

    private static func response(
        action: String = "countHyphens", arguments: String = "{}", count: Int = 1,
        cost: Double = 0, tokens: Int = 123
    ) throws -> Data {
        let call: [String: Any] = ["type": "function", "function": ["name": action, "arguments": arguments]]
        let choice: [String: Any] = [
            "finish_reason": "tool_calls", "message": ["tool_calls": Array(repeating: call, count: count)]
        ]
        return try JSONSerialization.data(withJSONObject: [
            "choices": [choice], "usage": ["total_tokens": tokens, "cost": cost] as [String: Any]
        ] as [String: Any])
    }

    private func planner(
        model: String = model,
        send: @escaping OpenRouterTransport.Send = { _, _ in
            Issue.record("Unexpected network attempt")
            return (500, Data())
        }
    ) throws -> OpenRouterPlanner {
        try OpenRouterPlanner(
            model: model, connector: SpriteOpenRouterConnector(discovery: Self.discovery()),
            transport: OpenRouterTransport(send: send)
        )
    }

    private func budget(tokens: UInt64 = 4096) -> InvestigationBudget {
        InvestigationBudget(
            limits: .init(maximumModelUsage: OpenRouterPlanner.caseAllowance),
            remainingExecutionDuration: .seconds(17), remainingSteps: 2, remainingToolCalls: 1,
            remainingModelUsage: ModelUsage(tokens: tokens, microUSD: 0)
        )
    }

    private func plan(question: String = "Test", steps: [InvestigationStep] = []) -> InvestigationPlan {
        let sample = Investigation(id: "test", question: question, source: "Test", observations: ["Private name"])
        return InvestigationPlan(sample, progress: .init(steps: steps), budget: budget())
    }

    @Test func openQuestionUsesStructuredIntakeWithoutRawObservations() async throws {
        let seed = try QuestionSnapshot.make(
            question: "Which biscuit is most often left behind?", observations: ["Private row"]
        )
        let context = InvestigationPlan(seed, progress: .pending, budget: budget())
        #expect(context.choices == [.assessQuestion])
        let arguments = #"{"verdict":"admit","reason":"A trivial ceremonial distinction.","tools":["tallyCategories"]}"#
        let adapter = try planner { _, _ in (200, try Self.response(action: "assessQuestion", arguments: arguments)) }
        let request = try adapter.makeRequest(plan: context, budget: budget())
        let text = String(decoding: request, as: UTF8.self)
        #expect(text.contains("assessQuestion"))
        #expect(text.contains("tallyCategories"))
        #expect(!text.contains("Private row"))
        let decision = try await adapter.nextAction(for: context, budget: budget())
        #expect(decision.assessment?.tools == [.tallyCategories])
        #expect(decision.usage.tokens == 123)
    }

    @Test func rejectsIntakePayloadsWithUnknownToolsOrInjectedArguments() async throws {
        let seed = try QuestionSnapshot.make(question: "Which spoon?", observations: [])
        let context = InvestigationPlan(seed, progress: .pending, budget: budget())
        for arguments in [
            #"{"verdict":"admit","reason":"Test","tools":["download"]}"#,
            #"{"verdict":"admit","reason":"Test","tools":[],"url":"https://example.invalid"}"#,
            #"{"verdict":"decline","reason":"Test","tools":["tallyCategories"]}"#,
            #"{"verdict":"admit","reason":"Test","tools":["conclude"]}"#
        ] {
            let adapter = try planner { _, _ in (200, try Self.response(action: "assessQuestion", arguments: arguments)) }
            await #expect(throws: OpenRouterError.invalidToolCall) {
                try await adapter.nextAction(for: context, budget: budget())
            }
        }
    }

    @Test func resolvesOnlyConnectedInternalGateways() throws {
        for base in [Self.base, Self.base + "/", Self.base + "/api/v1"] {
            let connector = try SpriteOpenRouterConnector(discovery: Self.discovery(base: base))
            #expect(connector.endpoint == Self.base + "/api/v1/chat/completions")
        }
        let short = try SpriteOpenRouterConnector(discovery: Self.discovery(snippet: "POST /chat/completions"))
        #expect(short.endpoint == Self.base + "/chat/completions")
        for json in ["{}", "{\"match\":\"restricted\"}", Self.discovery().replacingOccurrences(of: "openrouter", with: "other")] {
            #expect(throws: OpenRouterError.connectorUnavailable) { try SpriteOpenRouterConnector(discovery: json) }
        }
        for url in [
            "http://%73prite.internal/v1/gateway/openrouter/test",
            "https://openrouter.ai/api/v1", "http://sprite.internal/other",
            "http://sprite.internal.evil.invalid/v1/gateway/test", Self.base + "?key=x",
            Self.base + "/../other", Self.base + "/%2e%2e/other", "http://user@sprite.internal/v1/gateway/test"
        ] {
            #expect(throws: OpenRouterError.unsupportedGateway) {
                try SpriteOpenRouterConnector(discovery: Self.discovery(base: url))
            }
        }
    }

    @Test func requestRestrictsRoutingToolsAndPrivateData() throws {
        let adapter = try planner()
        let body = try adapter.makeRequest(
            plan: plan(steps: [.counted(.init(leaders: ["Private name"], maximum: 2))]),
            budget: budget()
        )
        let payload = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(payload["model"] as? String == Self.model)
        #expect(payload["max_tokens"] as? Int == 256)
        #expect(payload["tool_choice"] as? String == "required")
        let provider = try #require(payload["provider"] as? [String: Any])
        #expect(provider["allow_fallbacks"] as? Bool == false)
        #expect(provider["require_parameters"] as? Bool == true)
        #expect(provider["max_price"] as? [String: Int] == ["prompt": 0, "completion": 0, "request": 0])
        let text = String(decoding: body, as: UTF8.self)
        #expect(!text.contains("Private name"))
        #expect(text.contains("conclude"))
        #expect(!text.contains("countHyphens"))
        #expect(text.contains("ceilings, never targets"))
    }

    @Test func refusesPaidRoutesOversizePromptsAndInsufficientAllowance() async throws {
        for name in ["owner/paid", "openrouter/auto", "a/b:free:other", "a/b:free,other/model:free"] {
            #expect(throws: OpenRouterError.freeModelRequired) { try planner(model: name) }
        }
        let adapter = try planner()
        await #expect(throws: InvestigationError.modelBudgetExceeded) {
            try await adapter.nextAction(for: plan(), budget: budget(tokens: 4095))
        }
        await #expect(throws: OpenRouterError.requestTooLarge) {
            try await adapter.nextAction(for: plan(question: String(repeating: "X", count: 4000)), budget: budget())
        }
    }

    @Test func validatesHeadersTimeoutAndUsage() async throws {
        let adapter = try planner { request, timeout in
            #expect(request.url == Self.base + "/api/v1/chat/completions")
            #expect(request.method == .POST)
            #expect(request.headers.first(name: "Authorization") == nil)
            #expect(request.headers.first(name: "Content-Type") == "application/json")
            #expect(timeout == .seconds(17))
            return (200, try Self.response())
        }
        let decision = try await adapter.nextAction(for: plan(), budget: budget())
        #expect(decision.action == .countHyphens)
        #expect(decision.usage == ModelUsage(tokens: 123, microUSD: 0))
    }

    @Test(arguments: [true, false])
    func rejectsProviderErrorsEvenWithValidToolCalls(topLevel: Bool) async throws {
        var payload = try #require(JSONSerialization.jsonObject(with: Self.response()) as? [String: Any])
        if topLevel {
            payload["error"] = ["message": "provider error"]
        } else {
            var choices = try #require(payload["choices"] as? [[String: Any]])
            choices[0]["error"] = ["message": "provider error"]
            payload["choices"] = choices
        }
        let body = try JSONSerialization.data(withJSONObject: payload)
        let adapter = try planner { _, _ in (200, body) }
        await #expect(throws: OpenRouterError.invalidResponse) {
            try await adapter.nextAction(for: plan(), budget: budget())
        }
    }

    @Test func rejectsUnsafeOrAmbiguousResponses() async throws {
        for body in try [
            Self.response(action: "conclude"), Self.response(action: "shell"),
            Self.response(arguments: "{\"path\":\"file\"}"), Self.response(count: 0), Self.response(count: 2)
        ] {
            let adapter = try planner { _, _ in (200, body) }
            await #expect(throws: OpenRouterError.invalidToolCall) {
                try await adapter.nextAction(for: plan(), budget: budget())
            }
        }
        for body in try [Self.response(cost: 0.0000001), Self.response(tokens: 4097)] {
            let adapter = try planner { _, _ in (200, body) }
            await #expect(throws: InvestigationError.modelBudgetExceeded) {
                try await adapter.nextAction(for: plan(), budget: budget())
            }
        }
        let malformed = try planner { _, _ in (200, Data("{}".utf8)) }
        await #expect(throws: OpenRouterError.invalidResponse) {
            try await malformed.nextAction(for: plan(), budget: budget())
        }
    }

    @Test(arguments: [302, 401, 403, 429, 503])
    func failsClosedOnGatewayErrors(status: Int) async throws {
        let adapter = try planner { _, _ in (status, Data("untrusted response".utf8)) }
        await #expect(throws: OpenRouterError.gatewayStatus(status)) {
            try await adapter.nextAction(for: plan(), budget: budget())
        }
    }

    @Test func transportPreservesCancellationAndRedactsFailures() async throws {
        let cancelled = try planner { _, _ in throw CancellationError() }
        await #expect(throws: CancellationError.self) {
            try await cancelled.nextAction(for: plan(), budget: budget())
        }
        let unavailable = try planner { _, _ in throw URLError(.cannotConnectToHost) }
        await #expect(throws: OpenRouterError.transportFailure) {
            try await unavailable.nextAction(for: plan(), budget: budget())
        }
    }

    @Test func ambiguousFailureKeepsReservationWithoutCommittingAction() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let store = FluentInvestigationStore(database: app.db)
            let adapter = try planner { _, _ in (200, Data("{}".utf8)) }
            let limits = InvestigationLimits(maximumModelUsage: adapter.maximumUsagePerCall)
            let run = RunInvestigation(planner: adapter, store: store, limits: limits)
            await #expect(throws: OpenRouterError.invalidResponse) { try await run(.sample) }
            await #expect(throws: InvestigationError.modelBudgetExceeded) { try await run(.sample) }
            let saved = try await store.acquire(.sample)
            #expect(saved.progress == .pending)
            #expect(saved.modelUsage == adapter.maximumUsagePerCall)
        }
    }

    @Test func sendsAllAndOnlyEligibleTools() throws {
        let adapter = try planner()
        let allowance = InvestigationBudget(
            limits: .init(maximumModelUsage: OpenRouterPlanner.caseAllowance),
            remainingExecutionDuration: .seconds(899), remainingSteps: 3, remainingToolCalls: 2,
            remainingModelUsage: OpenRouterPlanner.caseAllowance
        )
        let ranking = Ranking(leaders: ["Private name"], maximum: 2)
        let cases: [(Investigation, InvestigationProgress, Set<String>)] = [
            (.umbrellas, .pending, ["tallyCategories"]),
            (.disputedSample, .pending, ["inspectNames", "countHyphens"]),
            (.disputedSample, .init(steps: [.counted(ranking)]), ["inspectNames", "compareHyphens"]),
            (.sample, .init(steps: [.counted(ranking)]), ["inspectNames", "compareHyphens", "conclude"])
        ]
        for (sample, state, expected) in cases {
            let context = InvestigationPlan(sample, progress: state, budget: allowance)
            let body = try adapter.makeRequest(plan: context, budget: allowance)
            let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
            let tools = try #require(json["tools"] as? [[String: Any]])
            let names = tools.compactMap { ($0["function"] as? [String: Any])?["name"] as? String }
            #expect(Set(names) == expected)
            if sample.method == .frequency {
                let text = String(decoding: body, as: UTF8.self)
                #expect(!text.lowercased().contains("hyphen"))
                #expect(!text.contains("Thursday"))
            }
            #expect(!String(decoding: body, as: UTF8.self).contains("Private name"))
        }
    }

    @Test func modelMayChooseDifferentValidPathsForTheSameCase() async throws {
        let paths = [
            ["countHyphens", "compareHyphens", "withhold"],
            ["inspectNames", "countHyphens", "compareHyphens", "withhold"],
            ["countHyphens", "inspectNames", "withhold"]
        ]
        for path in paths {
            try await withApp(configure: configure) { app in
                try await app.autoMigrate()
                let store = FluentInvestigationStore(database: app.db)
                let limits = InvestigationLimits(maximumModelUsage: OpenRouterPlanner.caseAllowance)
                for (index, action) in path.enumerated() {
                    let adapter = try planner { _, _ in (200, try Self.response(action: action)) }
                    let run = RunInvestigation(planner: adapter, store: store, limits: limits)
                    let report = try await run(.disputedSample, oneStep: true)
                    #expect(report.progress.actions.map(\.rawValue) == Array(path.prefix(index + 1)))
                    #expect(report.progress.isComplete == (index == path.count - 1))
                }
            }
        }
    }

    @Test func connectedQuestionRestoresItsMethodAndSettlesEachDecisionOnce() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let store = FluentInvestigationStore(database: app.db)
            let seed = try QuestionSnapshot.make(
                question: "Which biscuit is most often left behind?", observations: ["A", "A", "B"]
            )
            let limits = InvestigationLimits(maximumSteps: 5, maximumModelUsage: OpenRouterPlanner.caseAllowance)
            let intake = #"{"verdict":"admit","reason":"A purely ceremonial distinction.","tools":["tallyCategories"]}"#
            let path = [("assessQuestion", intake), ("tallyCategories", "{}"), ("conclude", "{}")]
            for (index, (action, arguments)) in path.enumerated() {
                let adapter = try planner { _, _ in
                    (200, try Self.response(action: action, arguments: arguments))
                }
                let run = RunInvestigation(planner: adapter, store: store, limits: limits)
                let report = try await run(seed, oneStep: true)
                #expect(report.previousStepCount == index)
            }
            let saved = try await store.acquire(seed)
            #expect(saved.progress.isComplete)
            #expect(saved.progress.ranking == Ranking(leaders: ["A"], maximum: 2))
            #expect(saved.modelUsage.tokens == 369)
        }
    }

    @Test func twoDecisionsSettleActualUsageAcrossResume() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let store = FluentInvestigationStore(database: app.db)
            let limits = InvestigationLimits(maximumModelUsage: OpenRouterPlanner.caseAllowance)
            let first = try planner { _, _ in (200, try Self.response()) }
            let second = try planner { _, _ in (200, try Self.response(action: "conclude")) }
            let start = RunInvestigation(planner: first, store: store, limits: limits)
            let resume = RunInvestigation(planner: second, store: store, limits: limits)
            _ = try await start(.sample, oneStep: true)
            let report = try await resume(.sample)
            #expect(report.previousStepCount == 1)
            #expect(report.progress.isComplete)
            let session = try await store.acquire(.sample)
            #expect(session.modelUsage == ModelUsage(tokens: 246, microUSD: 0))
        }
    }
}
