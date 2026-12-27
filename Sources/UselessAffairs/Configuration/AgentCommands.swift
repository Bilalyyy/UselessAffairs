import Fluent
import Vapor

func registerInvestigationCommand(_ app: Application) {
    let store = FluentInvestigationStore(database: app.db)
    let command = InvestigateCommand { [client = app.http.client.shared] model, selection, tavily in
        let sample: Investigation = switch selection {
        case .hyphens: .sample
        case .disputed: .disputedSample
        case .umbrellas: .umbrellas
        case .question(let text, let observations):
            try QuestionSnapshot.make(question: text, observations: observations)
        }
        // Intake is a separate committed decision. Keep the existing tool and spending caps.
        var limits = InvestigationLimits()
        if sample.method == .question { limits.maximumSteps += 1 }
        guard let model else {
            return (RunInvestigation(planner: OfflineInvestigationPlanner(), store: store, limits: limits), sample)
        }
        let discovery = try ConnectorDiscovery.openRouter()
        let transport = SpriteTransport(client: client)
        let search = tavily ? try ConnectorDiscovery.webSearch(using: transport) : nil
        let planner = try OpenRouterPlanner(
            model: model, connector: discovery,
            transport: transport, research: tavily
        )
        if tavily {
            // Intake and a final decision surround one pair of checkpoints per search.
            limits.maximumModelUsage = OpenRouterPlanner.researchAllowance
            limits.maximumToolCalls = ResearchBudget.maximumCredits
            limits.maximumSteps = 2 + 2 * WebResearchMission.maximumSearches
        } else {
            limits.maximumModelUsage = OpenRouterPlanner.caseAllowance
        }
        let fallbacks = try fallbackModels(primary: model).map {
            try OpenRouterPlanner(model: $0, connector: discovery, transport: transport, research: tavily)
        }
        let connected = Investigation(
            id: "\(sample.id)-openrouter-\(planner.model)\(tavily ? ":tavily" : "")", question: sample.question,
            source: sample.source, observations: sample.observations, method: sample.method,
            webEnabled: tavily ? true : nil, objection: sample.objection
        )
        return (RunInvestigation(planner: planner, store: store, limits: limits, webSearch: search, fallbackPlanners: fallbacks), connected)
    }
    app.asyncCommands.use(command, as: "investigate")
}

func registerTopicSelectionCommand(_ app: Application) {
    let editions = FluentTopicStore(database: app.db)
    let select = SelectTopicCommand { [client = app.http.client.shared] model in
        let transport = SpriteTransport(client: client)
        let gateway = try ConnectorDiscovery.openRouter()
        return try SelectDailyTopics(
            store: editions,
            desk: OpenRouterEditorialDesk(model: model, gateway: gateway, transport: transport),
            search: ConnectorDiscovery.webSearch(using: transport),
            fallbackDesks: fallbackModels(primary: model).map {
                try OpenRouterEditorialDesk(model: $0, gateway: gateway, transport: transport)
            }
        )
    }
    app.asyncCommands.use(select, as: "select-topic")
}

// Resolve connectors only when the selected command needs them. Offline
// investigations and HTTP startup require no Sprite discovery records.
private enum ConnectorDiscovery {
    static func openRouter() throws -> SpriteGateway {
        guard let data = Environment.get("MUA_SPRITE_DISCOVERY") else {
            throw ConnectorError.connectorUnavailable
        }
        return try SpriteGateway(discovery: data)
    }

    static func webSearch(using transport: SpriteTransport) throws -> TavilySearch {
        guard let data = Environment.get("MUA_TAVILY_DISCOVERY") else {
            throw ConnectorError.connectorUnavailable
        }
        return try TavilySearch(discovery: data, transport: transport)
    }
}

func registerDueInvestigationCommand(_ app: Application) {
    let store = FluentInvestigationStore(database: app.db)
    let queue = FluentWinningCaseQueue(database: app.db)
    let command = InvestigateDueCommand { [client = app.http.client.shared] model in
        RunDueInvestigation(queue: queue) { item in
            let transport = SpriteTransport(client: client)
            let gateway = try ConnectorDiscovery.openRouter()
            let planner = try OpenRouterPlanner(
                model: model, connector: gateway, transport: transport, research: true
            )
            return try RunInvestigation(
                planner: planner, store: store,
                limits: item.limits(modelAllowance: OpenRouterPlanner.researchAllowance, perCall: planner.maximumUsagePerCall),
                webSearch: ConnectorDiscovery.webSearch(using: transport),
                fallbackPlanners: fallbackModels(primary: model).map {
                    try OpenRouterPlanner(model: $0, connector: gateway, transport: transport, research: true)
                }
            )
        }
    }
    app.asyncCommands.use(command, as: "investigate-due")
}

// The primary stays part of the manual case ID. Changing backup models does
// not fork the investigation or reset its journal and spending limits.
func fallbackModels(primary: String, configured: String? = Environment.get("MUA_FALLBACK_MODELS")) throws -> [String] {
    guard let configured, !configured.isEmpty else { return [] }
    let models = configured.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
    guard models.count <= 2, !models.contains(""), Set(models + [primary]).count == models.count + 1 else {
        throw ConnectorError.freeModelRequired
    }
    try models.forEach(SpriteGateway.validateFreeID)
    return models
}
