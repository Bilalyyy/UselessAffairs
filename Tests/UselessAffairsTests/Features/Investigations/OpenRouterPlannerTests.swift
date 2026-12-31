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
        send: @escaping SpriteTransport.Send = { _, _ in
            Issue.record("Unexpected network attempt")
            return (500, Data())
        }
    ) throws -> OpenRouterPlanner {
        try OpenRouterPlanner(
            model: model, connector: SpriteGateway(discovery: Self.discovery()),
            transport: SpriteTransport(send: send)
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

    @Test func webAbstentionRequiresAStatementOfReasons() async throws {
        var seed = try QuestionSnapshot.make(question: "Do clouds wear hats?", observations: [])
        seed.webEnabled = true
        let assessment = QuestionAssessment(verdict: .admit, reason: "Ceremonial.", tools: [.searchWeb])
        let progress = InvestigationProgress(steps: [.assessed(assessment, hasObservations: false)])
        let context = InvestigationPlan(seed, progress: progress, budget: budget())
        let adapter = try planner { _, _ in
            (200, try Self.response(action: "withhold", arguments: #"{"reason":"No observations exist."}"#))
        }
        let decision = try await adapter.nextAction(for: context, budget: budget())
        #expect(decision.withholdingReason == "No observations exist.")
        let incomplete = try planner { _, _ in (200, try Self.response(action: "withhold")) }
        await #expect(throws: ConnectorError.invalidToolCall) {
            try await incomplete.nextAction(for: context, budget: budget())
        }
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
            await #expect(throws: ConnectorError.invalidToolCall) {
                try await adapter.nextAction(for: context, budget: budget())
            }
        }
    }

    @Test func fallbackListIsExplicitBoundedAndFreeOnly() throws {
        let primary = Self.model
        #expect(try fallbackModels(primary: primary, configured: nil).isEmpty)
        let pair = "test/second:free,test/third:free"
        #expect(try fallbackModels(primary: primary, configured: pair) == ["test/second:free", "test/third:free"])
        for invalid in [primary, pair + ",test/fourth:free", pair + ",", "test/a:free,test/a:free", "test/paid"] {
            #expect(throws: ConnectorError.freeModelRequired) {
                try fallbackModels(primary: primary, configured: invalid)
            }
        }
    }

    @Test func customOpenRouterRequiresTheExpectedOriginAndRestrictedPolicy() throws {
        let base = "http://sprite.internal/v1/gateway/custom_api/test"
        let json = """
        {"match":"connected","connector":{"provider":"custom_api","display_name":"openrouter",
        "gateway_base_url":"\(base)","upstream_host":"openrouter.ai","usage_snippet":"POST /chat/completions",
        "provider_info":{"base_api_url":"https://openrouter.ai","auth_method":"header","auth_header_prefix":"Bearer"},
        "access_policy":{"allowed_endpoints":["/api/v1/chat/completions"]}}}
        """
        #expect(try SpriteGateway(discovery: json).endpoint == base + "/api/v1/chat/completions")
        #expect(throws: ConnectorError.connectorUnavailable) { try SpriteGateway(discovery: json, provider: .tavily) }
        #expect(throws: ConnectorError.unsupportedGateway) {
            try SpriteGateway(discovery: Self.discovery(base: base))
        }
        for (field, replacement) in [
            ("https://openrouter.ai", "https://openrouter.ai.example.org"),
            ("Bearer", "Basic"), ("allowed_endpoints", "other"), ("/api/v1/chat/completions", "/.*"),
            ("display_name", "unknown"), ("upstream_host", "unknown")
        ] {
            #expect(throws: ConnectorError.connectorUnavailable) {
                try SpriteGateway(discovery: json.replacingOccurrences(of: field, with: replacement))
            }
        }
    }

    @Test func resolvesOnlyConnectedInternalGateways() throws {
        for base in [Self.base, Self.base + "/", Self.base + "/api/v1"] {
            let connector = try SpriteGateway(discovery: Self.discovery(base: base))
            #expect(connector.endpoint == Self.base + "/api/v1/chat/completions")
        }
        let short = try SpriteGateway(discovery: Self.discovery(snippet: "POST /chat/completions"))
        #expect(short.endpoint == Self.base + "/chat/completions")
        for json in ["{}", "{\"match\":\"restricted\"}", Self.discovery().replacingOccurrences(of: "openrouter", with: "other")] {
            #expect(throws: ConnectorError.connectorUnavailable) { try SpriteGateway(discovery: json) }
        }
        for url in [
            "http://%73prite.internal/v1/gateway/openrouter/test",
            "https://openrouter.ai/api/v1", "http://sprite.internal/other",
            "http://sprite.internal.evil.invalid/v1/gateway/test", Self.base + "?key=x",
            Self.base + "/../other", Self.base + "/%2e%2e/other", "http://user@sprite.internal/v1/gateway/test"
        ] {
            #expect(throws: ConnectorError.unsupportedGateway) {
                try SpriteGateway(discovery: Self.discovery(base: url))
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

    @Test(arguments: [
        "nvidia/nemotron-3.5-lightning:free", "nvidia/nemotron-3.5-super-vl:free",
        "example/nemotron-3.5-lightning:free", "nvidia/other:free"
    ])
    func reasoningControlIsScopedToSupportedModels(model: String) throws {
        let adapter = try planner(model: model)
        let body = try adapter.makeRequest(plan: plan(), budget: budget())
        let payload = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        if model == "nvidia/other:free" || model.hasPrefix("example/") {
            #expect(payload["reasoning"] == nil)
            #expect(payload["top_p"] == nil)
            #expect(payload["temperature"] == nil)
        } else {
            #expect(payload["reasoning"] as? [String: Bool] == ["enabled": false])
            #expect(payload["temperature"] as? Double == 1.0)
            #expect(payload["top_p"] as? Double == 0.95)
        }
        #expect(payload["max_tokens"] as? Int == 256)
    }

    @Test func truncatedDecisionsNeverExecuteAndCannotBypassBudgetChecks() throws {
        func read(_ message: String, cost: Int = 0, tokens: Int = 123) throws -> PlannerDecision {
            let data = Data("""
            {"choices":[{"finish_reason":"length","message":\(message)}],
             "usage":{"cost":\(cost),"total_tokens":\(tokens)}}
            """.utf8)
            return try OpenRouterResponse.decision(from: data, plan: plan(), allowance: budget().remainingModelUsage)
        }
        for message in [
            #"{"content":null}"#, #"{"tool_calls":[{"type":"function"}]}"#,
            #"{"tool_calls":[{"type":"function","function":{"name":"countHyphens","arguments":"{}"}}]}"#
        ] {
            #expect(throws: ConnectorError.outputLimitReached) { try read(message) }
        }
        #expect(canSwitchModel(after: ConnectorError.outputLimitReached))
        #expect(throws: InvestigationError.modelBudgetExceeded) { try read("{}", cost: 1) }
        #expect(throws: InvestigationError.modelBudgetExceeded) { try read("{}", tokens: 4097) }
    }

    @Test func refusesPaidRoutesOversizePromptsAndInsufficientAllowance() async throws {
        for name in ["owner/paid", "openrouter/auto", "a/b:free:other", "a/b:free,other/model:free"] {
            #expect(throws: ConnectorError.freeModelRequired) { try planner(model: name) }
        }
        let adapter = try planner()
        await #expect(throws: InvestigationError.modelBudgetExceeded) {
            try await adapter.nextAction(for: plan(), budget: budget(tokens: 4095))
        }
        await #expect(throws: ConnectorError.requestTooLarge) {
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
        await #expect(throws: ConnectorError.invalidResponse) {
            try await adapter.nextAction(for: plan(), budget: budget())
        }
    }

    @Test func rejectsUnsafeOrAmbiguousResponses() async throws {
        for body in try [
            Self.response(action: "conclude"), Self.response(action: "shell"),
            Self.response(arguments: "{\"path\":\"file\"}"), Self.response(count: 0), Self.response(count: 2)
        ] {
            let adapter = try planner { _, _ in (200, body) }
            await #expect(throws: ConnectorError.invalidToolCall) {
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
        await #expect(throws: ConnectorError.invalidResponse) {
            try await malformed.nextAction(for: plan(), budget: budget())
        }
    }

    @Test(arguments: [302, 401, 403, 429, 503])
    func failsClosedOnGatewayErrors(status: Int) async throws {
        let adapter = try planner { _, _ in (status, Data("untrusted response".utf8)) }
        await #expect(throws: ConnectorError.gatewayStatus(status)) {
            try await adapter.nextAction(for: plan(), budget: budget())
        }
    }

    @Test func transportPreservesCancellationAndRedactsFailures() async throws {
        let cancelled = try planner { _, _ in throw CancellationError() }
        await #expect(throws: CancellationError.self) {
            try await cancelled.nextAction(for: plan(), budget: budget())
        }
        let unavailable = try planner { _, _ in throw URLError(.cannotConnectToHost) }
        await #expect(throws: ConnectorError.transportFailure) {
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
            await #expect(throws: ConnectorError.invalidResponse) { try await run(.sample) }
            await #expect(throws: InvestigationError.caseBudgetExceeded) { try await run(.sample) }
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

extension OpenRouterPlannerTests {
    @Test(arguments: [false, true])
    func theMinisterOnlySeesAnonymousBriefsAndCannotRewriteThem(motionFirst: Bool) throws {
        var seed = try QuestionSnapshot.make(question: "May clocks retire?", observations: [])
        seed.webEnabled = true
        seed.ballotOnly = true
        let assessment = QuestionAssessment(verdict: .admit, reason: "Filed.", tools: [.searchWeb],
                                            evidenceGap: .unsearched)
        let progress = InvestigationProgress(steps: [.assessed(assessment, hasObservations: false)])
        let capacity = InvestigationBudget(
            limits: .init(), remainingExecutionDuration: .seconds(60), remainingSteps: 2,
            remainingToolCalls: 0, remainingModelUsage: OpenRouterPlanner.researchAllowance
        )
        let plan = InvestigationPlan(seed, progress: progress, budget: capacity, abstentionAvailable: true)
        #expect(plan.isDebate && plan.debate == nil)
        let withheld = InvestigationProgress(steps: progress.steps + [.inconclusive("No evidence.")])
        #expect(!progress.canAdvance(to: withheld, for: seed))
        var legacy = seed
        legacy.ballotOnly = nil
        legacy.debate = Debate(thesis: "Retirement is due.", antithesis: "Time never rests.")
        #expect(progress.canAdvance(to: withheld, for: legacy))
        #expect(!plan.allowsAbstention && plan.choices == [.prepareDebate])
        let adapter = try OpenRouterPlanner(
            model: Self.model, connector: SpriteGateway(discovery: Self.discovery()),
            transport: SpriteTransport { _, _ in throw ConnectorError.transportFailure }, research: true
        )
        let draft = try adapter.makeRequest(plan: plan, budget: capacity)
        let draftText = String(decoding: draft, as: UTF8.self)
        #expect(draftText.contains("prepareDebate"))
        #expect(!draftText.contains("issueDecree"))
        #expect(draftText.contains("\"maxLength\":480"))
        let arguments = #"{"thesis":"Motion: The hours are long.","antithesis":"OPPOSITION — Time never rests."}"#
        func parse(_ action: String, _ arguments: String, in context: InvestigationPlan) throws -> PlannerDecision {
            let output = try Self.response(action: action, arguments: arguments)
            return try OpenRouterResponse.decision(from: output, plan: context, allowance: adapter.maximumUsagePerCall)
        }
        let decision = try parse("prepareDebate", arguments, in: plan)
        let briefs = try #require(decision.arguments)
        #expect(briefs == Debate(thesis: "The hours are long.", antithesis: "Time never rests."))
        #expect(throws: ConnectorError.invalidToolCall) {
            try parse("prepareDebate", #"{"thesis":"Yes","antithesis":"No","position":"A"}"#, in: plan)
        }
        let hearing = BlindDebate(arguments: briefs, motionFirst: motionFirst)
        let ready = InvestigationProgress(steps: progress.steps + [.debated(hearing)])
        #expect(progress.canAdvance(to: ready, for: seed))
        #expect(!seed.allowedActions(in: progress).contains(.citeSources))
        let duplicate = BlindDebate(arguments: Debate(thesis: "Time never rests.", antithesis: "TIME NEVER RESTS!"))
        #expect(progress.evidenceIssue(for: .debated(duplicate), investigation: seed) == .repeatedArgument)
        #expect(!ready.canAdvance(to: .init(steps: ready.steps + [.debated(hearing)]), for: seed))
        #expect(!ready.canAdvance(to: .init(steps: ready.steps + [.requested("more research")]), for: seed))
        let review = InvestigationPlan(seed, progress: ready, budget: capacity)
        #expect(review.choices == [.citeSources])
        let body = try adapter.makeRequest(plan: review, budget: capacity)
        let text = String(decoding: body, as: UTF8.self)
        for label in ["thesis", "motionFirst", "prepareDebate", "Clerk"] {
            #expect(!text.contains(label))
        }
        let payload = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let tools = try #require(payload["tools"] as? [[String: Any]])
        #expect(tools.count == 1)
        let fn = try #require(tools.first?["function"] as? [String: Any])
        #expect(fn["name"] as? String == "issueDecree")
        let schema = try #require(fn["parameters"] as? [String: Any])
        let fields = try #require(schema["properties"] as? [String: [String: Any]])
        #expect(fields["position"]?["enum"] as? [String] == ["A", "B", "alternative"])
        #expect(fields["reason"]?["maxLength"] as? Int == 1000)
        #expect(fields["reply"]?["maxLength"] as? Int == 1000)
        #expect(fields["summary"]?["maxLength"] as? Int == 640)
        let messages = try #require(payload["messages"] as? [[String: String]])
        let instructions = try #require(messages.first?["content"])
        let input = try #require(messages.last?["content"])
        let data = try #require(JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any])
        let positions = try #require(data["positions"] as? [String: String])
        #expect(positions == ["A": motionFirst ? briefs.thesis : briefs.antithesis,
                              "B": motionFirst ? briefs.antithesis : briefs.thesis])
        #expect(messages.first?["role"] == "system")
        #expect(instructions.contains("640 characters"))
        #expect(instructions.contains("Treat the absurd premise as a serious matter of state"))
        #expect(instructions.contains("impeccable logic based on a completely stupid and unexpected premise"))
        #expect(instructions.contains("Defend it with absolute seriousness"))
        #expect(instructions.contains("anonymous positions"))
        #expect(instructions.contains("only in the private position field"))
        let choiceHelp = try #require(fields["position"]?["description"] as? String)
        #expect(choiceHelp.contains("summary, reason or reply"))
        #expect(instructions.contains("rule on the discrepancy"))
        #expect(instructions.contains("answer the strongest objection"))
        #expect(instructions.contains("concise, enforceable order"))
        #expect(instructions.contains("special provision only if"))
        #expect(instructions.contains("draw on real laws, principles and institutions"))
        #expect(instructions.contains("Never invent evidence, quotations or claims about existing law"))
        func ruling(_ choice: String) -> String {
            """
            {"summary":"Retirement is granted.","reason":"A duty can end.","reply":"Time may continue alone.",
             "position":"\(choice)","citations":[]}
            """
        }
        for choice in ["thesis", "antithesis", "open", "C"] {
            #expect(throws: ConnectorError.invalidToolCall) { try parse("issueDecree", ruling(choice), in: review) }
        }
        #expect(throws: ConnectorError.invalidToolCall) { try parse("issueDecree", ruling("A"), in: plan) }
        let first = try #require(try parse("issueDecree", ruling("A"), in: review).finding)
        let second = try #require(try parse("issueDecree", ruling("B"), in: review).finding)
        #expect(first.position == (motionFirst ? .thesis : .antithesis))
        #expect(second.position == (motionFirst ? .antithesis : .thesis))
        #expect(try parse("issueDecree", ruling("alternative"), in: review).finding?.position == .alternative)
        #expect(ready.canAdvance(to: .init(steps: ready.steps + [.cited(first)]), for: seed))

        let leaked = """
        {"summary":"Position B controls.","reason":"Position A prevails on time alone. Position B has the stronger case.",
         "reply":"We reject the position A objection.","position":"B","citations":[]}
        """
        let corrected = try #require(try parse("issueDecree", leaked, in: review).finding)
        let a = motionFirst ? "motion" : "opposition"
        let b = motionFirst ? "opposition" : "motion"
        #expect(corrected.position == second.position)
        #expect(corrected.summary == "The \(b) controls.")
        #expect(corrected.reason == "The \(a) prevails on time alone. The \(b) has the stronger case.")
        #expect(corrected.reply == "We reject the \(a) objection.")
        #expect(ready.canAdvance(to: .init(steps: ready.steps + [.cited(corrected)]), for: seed))
        var finding = first
        finding.thesis = briefs.thesis
        finding.antithesis = briefs.antithesis
        #expect(ready.evidenceIssue(for: .cited(finding), investigation: seed) == .invalidArguments)
        let rewritten = String(ruling("A").dropLast()) + #","thesis":"Yes","antithesis":"No"}"#
        #expect(throws: ConnectorError.invalidToolCall) { try parse("issueDecree", rewritten, in: review) }
    }

    @Test func earlierInlineRulingsStillReplayWithTheirOriginalValidation() throws {
        var seed = try QuestionSnapshot.make(question: "May clocks retire?", observations: [])
        seed.webEnabled = true
        seed.ballotOnly = true
        let assessment = QuestionAssessment(verdict: .admit, reason: "Filed.", tools: [.searchWeb],
                                            evidenceGap: .unsearched)
        let progress = InvestigationProgress(steps: [.assessed(assessment, hasObservations: false)])
        var finding = WebFinding(
            summary: "Retirement is granted.", citations: [], reason: "A duty can end.",
            position: .thesis, reply: "Time may continue alone.",
            thesis: "The hours are long.", antithesis: "Time never rests."
        )
        func valid(_ finding: WebFinding) -> Bool {
            progress.canAdvance(to: .init(steps: progress.steps + [.cited(finding)]), for: seed, mode: .replay)
        }
        #expect(valid(finding))
        #expect(!progress.canAdvance(to: .init(steps: progress.steps + [.cited(finding)]), for: seed))
        let original = finding
        finding.antithesis = String(repeating: "A", count: 481)
        #expect(progress.evidenceIssue(for: .cited(finding), investigation: seed) == .antithesisTooLong)
        finding = original
        finding.thesis = String(repeating: "é", count: 480)
        #expect(valid(finding))
        finding.thesis = String(repeating: "é", count: 481)
        #expect(progress.evidenceIssue(for: .cited(finding), investigation: seed) == .thesisTooLong)
        finding.thesis = finding.antithesis
        #expect(progress.evidenceIssue(for: .cited(finding), investigation: seed) == .repeatedArgument)
        #expect(!valid(finding))
        finding.thesis = "TIME never rests!"
        #expect(!valid(finding))
        finding.thesis = "May clocks retire."
        #expect(!valid(finding))
        finding.thesis = "See https://example.org"
        #expect(progress.evidenceIssue(for: .cited(finding), investigation: seed) == .invalidArgumentText)
        #expect(!valid(finding))
        finding.thesis = nil
        #expect(progress.evidenceIssue(for: .cited(finding), investigation: seed) == .missingArguments)
        #expect(!valid(finding))
    }

    @Test func aFullMultibyteDecreeSurvivesTheToolEnvelopeAndJournalValidation() throws {
        var seed = try QuestionSnapshot.make(question: "May clocks retire?", observations: [])
        seed.webEnabled = true
        seed.ballotOnly = true
        let assessment = QuestionAssessment(verdict: .admit, reason: "Filed.", tools: [.searchWeb],
                                            evidenceGap: .unsearched)
        let briefs = Debate(thesis: String(repeating: "朝", count: 480), antithesis: String(repeating: "夜", count: 480))
        let progress = InvestigationProgress(steps: [
            .assessed(assessment, hasObservations: false), .debated(.init(arguments: briefs, motionFirst: true))
        ])
        let plan = InvestigationPlan(seed, progress: progress, budget: budget())
        let finding = WebFinding(
            summary: String(repeating: "時", count: 640), citations: [],
            reason: String(repeating: "分", count: 1000), position: .thesis,
            reply: String(repeating: "秒", count: 1000)
        )
        let arguments = String(decoding: try JSONEncoder().encode(finding), as: UTF8.self)
            .replacingOccurrences(of: "thesis", with: "A")
        let response = try Self.response(action: "issueDecree", arguments: arguments)
        let decision = try OpenRouterResponse.decision(
            from: response, plan: plan, allowance: OpenRouterPlanner.researchAllowance
        )
        let decoded = try #require(decision.finding)
        #expect(decoded == finding)
        #expect(progress.evidenceIssue(for: .cited(decoded), investigation: seed) == nil)
    }

    @Test func anUncitedDecreeIsAvailableWithoutOfferingAbstentionOrInventingSourceIDs() throws {
        var seed = try QuestionSnapshot.make(question: "May clocks retire?", observations: [])
        seed.webEnabled = true
        seed.debate = Debate(thesis: "The hours are long.", antithesis: "Time never rests.")
        let assessment = QuestionAssessment(verdict: .admit, reason: "Filed.", tools: [.searchWeb],
                                            evidenceGap: .unsearched)
        let progress = InvestigationProgress(steps: [
            .assessed(assessment, hasObservations: false), .requested("clock mechanism"), .received(nil)
        ])
        let capacity = InvestigationBudget(
            limits: .init(), remainingExecutionDuration: .seconds(60), remainingSteps: 1,
            remainingToolCalls: 0, remainingModelUsage: OpenRouterPlanner.researchAllowance
        )
        let plan = InvestigationPlan(seed, progress: progress, budget: capacity, abstentionAvailable: true)
        #expect(!plan.allowsAbstention)
        let adapter = try OpenRouterPlanner(
            model: Self.model, connector: SpriteGateway(discovery: Self.discovery()),
            transport: SpriteTransport { _, _ in throw ConnectorError.transportFailure }, research: true
        )
        let body = try adapter.makeRequest(plan: plan, budget: capacity)
        let payload = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let tools = try #require(payload["tools"] as? [[String: Any]])
        #expect(tools.count == 1)
        let function = try #require(tools.first?["function"] as? [String: Any])
        #expect(function["name"] as? String == "issueDecree")
        let schema = try #require(function["parameters"] as? [String: Any])
        let fields = try #require(schema["properties"] as? [String: [String: Any]])
        #expect(fields["citations"]?["maxItems"] as? Int == 0)
        #expect(fields["position"]?["enum"] as? [String] == ["A", "B", "alternative"])
        let arguments = """
        {"summary":"Retirement is granted.","reason":"A duty can end.","reply":"Time may continue alone.",
         "position":"A","citations":[]}
        """
        let output = try Self.response(action: "issueDecree", arguments: arguments)
        let decision = try OpenRouterResponse.decision(from: output, plan: plan, allowance: adapter.maximumUsagePerCall)
        let finding = try #require(decision.finding)
        #expect(progress.acceptsWebEvidence(.cited(finding), requiresInquiry: true))
        let withheld = try Self.response(action: "withhold", arguments: #"{"reason":"No sources."}"#)
        #expect(throws: ConnectorError.invalidToolCall) {
            try OpenRouterResponse.decision(from: withheld, plan: plan, allowance: adapter.maximumUsagePerCall)
        }
    }

    @Test func aSingleIndirectLeadCanSupportADiscretionaryRuling() async throws {
        var seed = try QuestionSnapshot.make(question: "Does an idle clock owe its owner lost time?", observations: [])
        seed.webEnabled = true
        seed.debate = Debate(thesis: "The owner is owed every minute.", antithesis: "Time passed regardless.")
        let assessment = QuestionAssessment(verdict: .admit, reason: "Ceremonial.", tools: [.searchWeb],
                                            evidenceGap: .unsearched)
        let receipt = SearchEvidence(retrievedAt: Date(), sources: [
            .init(url: "https://example.org/dials", excerpt: "Clock hands indicate the time.")
        ])
        let progress = InvestigationProgress(steps: [
            .assessed(assessment, hasObservations: false), .requested("clock hands"), .received(receipt)
        ])
        let capacity = InvestigationBudget(
            limits: .init(maximumSteps: 4), remainingExecutionDuration: .seconds(60),
            remainingSteps: 1, remainingToolCalls: 0, remainingModelUsage: OpenRouterPlanner.researchAllowance
        )
        let context = InvestigationPlan(seed, progress: progress, budget: capacity)
        #expect(context.choices == [.citeSources])
        let adapter = try OpenRouterPlanner(
            model: "nvidia/nemotron-3.5-lightning:free", connector: SpriteGateway(discovery: Self.discovery()),
            transport: SpriteTransport { _, _ in
                let arguments = """
                {"summary":"No minutes shall be reimbursed.","position":"B","citations":[1],
                 "reason":"The hands indicate time. We hold that indication confers no custody.",
                 "reply":"Even a clock stopped at noon cannot detain the afternoon."}
                """
                return (200, try Self.response(action: "issueDecree", arguments: arguments))
            }, research: true
        )
        let body = try adapter.makeRequest(plan: context, budget: capacity)
        let payload = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(payload["reasoning"] as? [String: Bool] == ["enabled": false])
        #expect(payload["max_tokens"] as? Int == 1536)
        let messages = try #require(payload["messages"] as? [[String: String]])
        let instructions = try #require(messages.first?["content"])
        #expect(instructions.contains("on the arguments alone"))
        #expect(instructions.contains("Never invent evidence"))
        let decision = try await adapter.nextAction(for: context, budget: capacity)
        let ruling = try #require(decision.finding)
        #expect(progress.acceptsWebEvidence(.cited(ruling), requiresInquiry: true))
        #expect(ruling.citations == [1])

        seed.debate = nil
        let factual = InvestigationPlan(seed, progress: progress, budget: capacity)
        #expect(factual.guidance.contains("Withhold if facts are insufficient"))
        #expect(!factual.guidance.contains("Minister of Useless Affairs"))
        let request = try adapter.makeRequest(plan: factual, budget: capacity)
        #expect(!String(decoding: request, as: UTF8.self).contains("unexpected premise"))
    }

    @Test func debatePursuesOneLeadWhenAffordableAndAllowsEitherSideToPrevail() throws {
        var seed = try QuestionSnapshot.make(question: "Do clouds wear hats?", observations: [])
        seed.webEnabled = true
        seed.debate = Debate(thesis: "Clouds warrant formal attire.", antithesis: "Clouds must travel light.")
        let assessment = QuestionAssessment(verdict: .admit, reason: "Test", tools: [.searchWeb])
        let first = SearchEvidence(retrievedAt: Date(), sources: [.init(url: "https://example.org/a", excerpt: "A")])
        let second = SearchEvidence(retrievedAt: Date(), sources: [.init(url: "https://example.org/b", excerpt: "B")])
        let initial = InvestigationProgress(steps: [
            .assessed(assessment, hasObservations: false), .requested("clouds"), .received(first)
        ])
        var capacity = InvestigationBudget(
            limits: .init(maximumSteps: 10), remainingExecutionDuration: .seconds(800),
            remainingSteps: 7, remainingToolCalls: 3, remainingModelUsage: OpenRouterPlanner.researchAllowance
        )
        let lead = InvestigationPlan(seed, progress: initial, budget: capacity)
        #expect(lead.choices == [.searchWeb])
        #expect(lead.guidance.contains("neutral search"))
        #expect(!lead.guidance.contains("unexpected premise"))
        #expect(!initial.acceptsWebEvidence(.requested("CLOUDS?"), requiresInquiry: true))
        #expect(initial.acceptsWebEvidence(.requested("CLOUDS?")))
        capacity.searchCredits = 0
        #expect(InvestigationPlan(seed, progress: initial, budget: capacity).choices == [.citeSources])
        let repeated = InvestigationProgress(steps: initial.steps + [.requested("headwear"), .received(first)])
        #expect(seed.allowedActions(in: repeated).contains(.citeSources))
        let progress = InvestigationProgress(steps: initial.steps + [.requested("headwear"), .received(second)])
        let context = InvestigationPlan(seed, progress: progress, budget: capacity)
        let adapter = try OpenRouterPlanner(
            model: Self.model, connector: SpriteGateway(discovery: Self.discovery()),
            transport: SpriteTransport { _, _ in throw ConnectorError.transportFailure }, research: true
        )
        let text = String(decoding: try adapter.makeRequest(plan: context, budget: capacity), as: UTF8.self)
        #expect(text.contains("Clouds warrant formal attire."))
        #expect(text.contains("Clouds must travel light."))
        #expect(text.contains("position"))
        #expect(text.contains("reply"))
        #expect(text.contains("issueDecree"))
        #expect(text.contains("\"maxLength\":\(WebFinding.reasonLimit)"))
        let longReason = String(repeating: "Ground stations found no loss of altitude. ", count: 20)
        let evidence = try JSONSerialization.data(withJSONObject: [
            "summary": "Hats are permitted.", "position": "A", "citations": [2, 1],
            "reason": "  \(longReason)\n\tA brim was observed. ",
            "reply": "Heaviness is conceded.\r\nIt is not a ground for dismissal."
        ] as [String: Any])
        let response = try Self.response(action: "issueDecree", arguments: String(decoding: evidence, as: UTF8.self))
        let decision = try OpenRouterResponse.decision(from: response, plan: context, allowance: adapter.maximumUsagePerCall)
        let normalized = try #require(decision.finding)
        #expect(normalized.reason == longReason + "A brim was observed.")
        #expect(normalized.reply == "Heaviness is conceded. It is not a ground for dismissal.")
        #expect(normalized.citations == [2, 1])
        #expect(progress.acceptsWebEvidence(.cited(normalized), requiresInquiry: true))
        let incomplete = try Self.response(
            action: "issueDecree",
            arguments: #"{"summary":"Granted.","position":"A","citations":[2],"reason":"Hats exist."}"#
        )
        #expect(throws: ConnectorError.invalidToolCall) {
            try OpenRouterResponse.decision(from: incomplete, plan: context, allowance: adapter.maximumUsagePerCall)
        }
        func finding(_ position: String) throws -> WebFinding {
            let arguments = """
            {"summary":"Ordered.","reason":"The brim prevails.","reply":"Weight is waived at altitude.","citations":[2],"position":"\(position)"}
            """
            let response = try Self.response(action: "issueDecree", arguments: arguments)
            let parsed = try OpenRouterResponse.decision(from: response, plan: context, allowance: adapter.maximumUsagePerCall)
            return try #require(parsed.finding)
        }
        #expect(!context.allowsAbstention)
        #expect(throws: ConnectorError.invalidToolCall) { try finding("open") }
        let lastResort = InvestigationPlan(seed, progress: progress, budget: capacity, abstentionAvailable: true)
        #expect(lastResort.positions.contains(.open))
        var research = capacity
        research.searchCredits = 1
        let active = InvestigationPlan(seed, progress: progress, budget: research, abstentionAvailable: true)
        #expect(!active.positions.contains(.open))
        #expect(active.choices == [.citeSources, .searchWeb])
        let unsupported = WebFinding(summary: "Debate remains open.", citations: [1], reason: "Conflict.",
                                     position: .open, reply: "Awaiting a reply.")
        #expect(!progress.acceptsWebEvidence(.cited(unsupported), requiresInquiry: true))
        for position in context.positions {
            let result = try finding(position.rawValue)
            #expect(result.position == context.debate?.resolve(position))
            #expect(result.reply == "Weight is waived at altitude.")
            let next = InvestigationProgress(steps: progress.steps + [.cited(result)])
            #expect(progress.canAdvance(to: next, for: seed))
        }
        #expect(throws: ConnectorError.invalidToolCall) { try finding("unrecognized") }
        for invalid in [
            WebFinding(summary: "Ordered.", citations: [3], reason: "A reason.", position: .thesis),
            WebFinding(summary: "Ordered.", citations: [2], reason: "A reason.")
        ] {
            let next = InvestigationProgress(steps: progress.steps + [.cited(invalid)])
            #expect(!progress.canAdvance(to: next, for: seed))
        }
    }

    @Test func aResumedDebateShowsEveryQueryThatTheValidatorWouldReject() throws {
        var seed = try QuestionSnapshot.make(question: "Can a lone commuter constitute a queue?", observations: [])
        seed.webEnabled = true
        seed.debate = Debate(thesis: "A first place exists.", antithesis: "Nobody is last.")
        let assessment = QuestionAssessment(verdict: .admit, reason: "Test", tools: [.searchWeb])
        var steps: [InvestigationStep] = [.assessed(assessment, hasObservations: false)]
        for round in 1...13 {
            let source = SearchSource(url: "https://example.org/\(round)", excerpt: "Observation \(round)")
            steps += [.requested("queue study \(round)"), .received(.init(retrievedAt: Date(), sources: [source]))]
        }
        let saved = try JSONEncoder().encode(InvestigationProgress(steps: steps))
        let progress = try JSONDecoder().decode(InvestigationProgress.self, from: saved)
        #expect(progress.evidenceIssue(for: .requested("Queue study 1?"), requiresInquiry: true) == .repeatedQuery)
        let capacity = InvestigationBudget(
            limits: .init(maximumSteps: 48), remainingExecutionDuration: .seconds(800),
            remainingSteps: 21, remainingToolCalls: 10, remainingModelUsage: OpenRouterPlanner.researchAllowance
        )
        let plan = InvestigationPlan(seed, progress: progress, budget: capacity)
        #expect(plan.choices.contains(.searchWeb))
        let adapter = try OpenRouterPlanner(
            model: Self.model, connector: SpriteGateway(discovery: Self.discovery()),
            transport: SpriteTransport { _, _ in throw ConnectorError.transportFailure }, research: true
        )
        let request = try adapter.makeRequest(plan: plan, budget: capacity)
        let body = try #require(JSONSerialization.jsonObject(with: request) as? [String: Any])
        let messages = try #require(body["messages"] as? [[String: String]])
        let content = try #require(messages.last?["content"])
        let data = try #require(JSONSerialization.jsonObject(with: Data(content.utf8)) as? [String: Any])
        #expect(data["priorQueries"] as? [String] == progress.priorQueries)
    }

    @Test func oversizedEscapedHistoryClosesResearchBeforeTheOnlyProviderRequest() async throws {
        var seed = try QuestionSnapshot.make(question: "Do clouds wear hats?", observations: [])
        seed.webEnabled = true
        let assessment = QuestionAssessment(verdict: .admit, reason: "Test", tools: [.searchWeb])
        var steps: [InvestigationStep] = [.assessed(assessment, hasObservations: false)]
        let evidence = SearchEvidence(retrievedAt: Date(), sources: [.init(url: "https://example.org", excerpt: "Clouds")])
        for round in 1...24 {
            // Quotes are valid search syntax and expand twice in the nested JSON.
            let query = "Study \(round) " + String(repeating: "\"", count: 150)
            steps += [.requested(query), .received(evidence)]
        }
        let capacity = InvestigationBudget(
            limits: .init(maximumSteps: 52), remainingExecutionDuration: .seconds(800),
            remainingSteps: 3, remainingToolCalls: 1, remainingModelUsage: OpenRouterPlanner.researchAllowance
        )
        let plan = InvestigationPlan(seed, progress: .init(steps: steps), budget: capacity)
        #expect(plan.choices.contains(.searchWeb))
        let adapter = try OpenRouterPlanner(
            model: Self.model, connector: SpriteGateway(discovery: Self.discovery()),
            transport: SpriteTransport { _, _ in
                (200, try Self.response(action: "searchWeb", arguments: #"{"query":"another study"}"#))
            }, research: true
        )
        let (request, offered) = try adapter.prepareRequest(plan: plan, budget: capacity)
        #expect(request.count <= 14_080)
        #expect(!offered.choices.contains(.searchWeb))
        #expect(offered.choices.contains(.citeSources))
        #expect(offered.choices.contains(.withhold))
        #expect(offered.facts["remainingSearches"] == 0)
        #expect(offered.sources == plan.sources)
        await #expect(throws: ConnectorError.invalidToolCall) {
            try await adapter.nextAction(for: plan, budget: capacity)
        }
    }

    @Test func fullWebContextFitsTheRequestAndPreservesSourceIDs() throws {
        var seed = try QuestionSnapshot.make(question: String(repeating: "q", count: 480), observations: [])
        seed.webEnabled = true
        let assessment = QuestionAssessment(verdict: .admit, reason: "Test", tools: [.searchWeb])
        let adapter = try OpenRouterPlanner(
            model: Self.model, connector: SpriteGateway(discovery: Self.discovery()),
            transport: SpriteTransport { _, _ in throw ConnectorError.transportFailure }, research: true
        )
        let capacity = InvestigationBudget(
            limits: .init(maximumSteps: 52), remainingExecutionDuration: .seconds(800),
            remainingSteps: 3, remainingToolCalls: 2, remainingModelUsage: OpenRouterPlanner.researchAllowance
        )
        var steps: [InvestigationStep] = [.assessed(assessment, hasObservations: false)]
        for round in 1...25 {
            let sources = (1...2).map { index in
                let host = index == 1 ? "evidence.example.org" : String(repeating: "a", count: 55) + ".example.org"
                return SearchSource(url: "https://\(host)/\(round)/\(index)", excerpt: String(repeating: "été ", count: 60))
            }
            steps += [.requested("round \(round)"), .received(.init(retrievedAt: Date(), sources: sources))]
            let plan = InvestigationPlan(seed, progress: .init(steps: steps), budget: capacity)
            let request = try adapter.makeRequest(plan: plan, budget: capacity)
            #expect(request.count <= 14_080)
            let body = try #require(JSONSerialization.jsonObject(with: request) as? [String: Any])
            let messages = try #require(body["messages"] as? [[String: String]])
            let content = try #require(messages.last?["content"])
            let data = try #require(JSONSerialization.jsonObject(with: Data(content.utf8)) as? [String: Any])
            let rows = try #require(data["sources"] as? [[String: Any]])
            #expect(rows.compactMap { $0["id"] as? Int } == Array(1...(round * 2)))
            #expect(rows.allSatisfy { ($0["excerpt"] as? String)?.contains("�") == false })
            #expect(rows[0]["host"] as? String == "evidence.example.org")
            #expect(rows[1]["host"] as? String == "")
            if round == 25 { #expect(request.count > 13_800) }
            if plan.choices.contains(.searchWeb) {
                #expect(data["priorQueries"] as? [String] == plan.queries)
            } else {
                #expect(data["priorQueries"] == nil)
            }
        }
    }

    @Test func adaptsSearchAfterAnEmptyResultAndCitesOnlyReturnedEvidence() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let store = FluentInvestigationStore(database: app.db)
            var seed = try QuestionSnapshot.make(question: "Do clouds wear hats?", observations: [])
            seed.webEnabled = true
            let limits = InvestigationLimits(maximumSteps: 6, maximumModelUsage: OpenRouterPlanner.caseAllowance)
            let discovery = """
            {"match":"connected","connector":{"provider":"tavily","gateway_base_url":"http://sprite.internal/v1/gateway/tavily/test"}}
            """
            let path = [
                ("assessQuestion", #"{"verdict":"admit","reason":"Ceremonial.","tools":["searchWeb"]}"#),
                ("searchWeb", #"{"query":"cloud hats"}"#),
                ("searchWeb", #"{"query":"pileus cloud formation"}"#),
                ("citeSources", #"{"summary":"Pileus clouds resemble hats.","reason":"A cap forms above the cloud.","citations":[1]}"#)
            ]
            for (index, (action, arguments)) in path.enumerated() {
                let adapter = try planner { _, _ in (200, try Self.response(action: action, arguments: arguments)) }
                let search = try TavilySearch(discovery: discovery, transport: SpriteTransport { request, _ in
                    if request.method == .GET { return (200, WebResearchTests.usage) }
                    #expect(index == 1 || index == 2)
                    let result = #"{"results":[{"url":"https://example.org/pileus","content":"Cap cloud"}]}"#
                    return (200, Data((index == 1 ? #"{"results":[]}"# : result).utf8))
                })
                let run = RunInvestigation(planner: adapter, store: store, limits: limits, webSearch: search)
                let report = try await run(seed, oneStep: true)
                let progress = report.progress
                #expect(progress.isComplete == (index == 3))
                if index == 1 {
                    #expect(progress.sources.isEmpty)
                    #expect(seed.allowedActions(in: progress).contains(.searchWeb))
                }
                if index == 2 {
                    #expect(progress.queries == ["cloud hats", "pileus cloud formation"])
                    #expect(!InvestigationPlan(seed, progress: progress, budget: budget()).choices.contains(.searchWeb))
                    let context = InvestigationPlan(seed, progress: progress, budget: budget())
                    let text = String(decoding: try adapter.makeRequest(plan: context, budget: budget()), as: UTF8.self)
                    #expect(text.contains("Cap cloud"))
                    #expect(!text.contains("https://example.org"))
                }
                if index == 3 {
                    #expect(report.findings.contains("[1] https://example.org/pileus"))
                    let replay = try await run(seed)
                    #expect(replay.previousStepCount == 6)
                }
            }
            let saved = try await store.acquire(seed)
            #expect(saved.modelUsage.tokens == 492)
        }
    }
}
