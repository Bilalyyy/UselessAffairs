import Fluent
import Vapor

func registerInvestigationCommand(_ app: Application) {
    let store = FluentInvestigationStore(database: app.db)
    let diagnostics = InvestigationDiagnostics(record: FluentInvestigationDiagnostics(database: app.db).record)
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
            return (RunInvestigation(planner: OfflineInvestigationPlanner(), store: store, limits: limits, diagnostics: diagnostics), sample)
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
        let runner = RunInvestigation(
            planner: planner, store: store, limits: limits, webSearch: search,
            fallbackPlanners: fallbacks, diagnostics: diagnostics
        )
        return (runner, connected)
    }
    app.asyncCommands.use(command, as: "investigate")
}

func registerDailyCommands(
    _ app: Application, ballots: any DailyBallots, policy: ConsultationPolicy, communications: CommunicationSettings
) {
    let editions = FluentTopicStore(database: app.db, schedule: policy.schedule)
    let makeSelection: @Sendable (String) throws -> SelectDailyTopics = { [client = app.http.client.shared] model in
        try SpriteGateway.validateFreeID(model)
        return SelectDailyTopics(store: editions, commission: FoundingCommission()) {
            let transport = SpriteTransport(client: client)
            let gateway = try ConnectorDiscovery.openRouter()
            let desk = try OpenRouterEditorialDesk(model: model, gateway: gateway, transport: transport)
            let fallbacks = try fallbackModels(primary: model).map {
                try OpenRouterEditorialDesk(model: $0, gateway: gateway, transport: transport)
            }
            return (desk, fallbacks)
        }
    }
    let store = FluentInvestigationStore(database: app.db)
    let queue = FluentWinningCaseQueue(database: app.db, noticeTarget: communications.noticeTarget)
    let diagnostics = InvestigationDiagnostics(record: FluentInvestigationDiagnostics(database: app.db).record)
    let makeWorker: @Sendable (String) -> RunDueInvestigation = { [client = app.http.client.shared] model in
        RunDueInvestigation(queue: queue, diagnostics: diagnostics) { item in
            let transport = SpriteTransport(client: client)
            let gateway = try ConnectorDiscovery.openRouter()
            let planner = try OpenRouterPlanner(
                model: model, connector: gateway, transport: transport, research: true
            )
            return try RunInvestigation(
                planner: planner, store: store,
                limits: item.limits(modelAllowance: OpenRouterPlanner.researchAllowance, perCall: planner.maximumUsagePerCall),
                webSearch: item.finalReviewOnly ? nil : ConnectorDiscovery.webSearch(using: transport),
                fallbackPlanners: fallbackModels(primary: model).map {
                    try OpenRouterPlanner(model: $0, connector: gateway, transport: transport, research: true)
                }
            )
        }
    }
    let refinements = FluentRefinementStore(database: app.db)
    let agenda = FluentSessionAgenda(database: app.db)
    let docket = FluentCitizenRegister(database: app.db)
    let reviews = FluentReviewDocket(database: app.db)
    let archive = FluentTopicArchive(database: app.db)
    let cycle = DailyCycleCommand(policy: policy, maintainArchive: archive.maintain) { [client = app.http.client.shared] model in
        try SpriteGateway.validateFreeID(model)
        let refine = RefineReserve(editions: editions, store: refinements) {
            try OpenRouterEditorialDesk(model: model, gateway: ConnectorDiscovery.openRouter(),
                                        transport: SpriteTransport(client: client))
        }
        let hearing = HearCitizenMotion(docket: docket) { attempt in
            let models = try [model] + fallbackModels(primary: model)
            return try OpenRouterCitizenDesk(
                model: models[(attempt - 1) % models.count], gateway: ConnectorDiscovery.openRouter(),
                transport: SpriteTransport(client: client)
            )
        }
        let review = ReviewDecrees(docket: reviews) { attempt in
            let models = try [model] + fallbackModels(primary: model)
            return try OpenRouterReviewDesk(
                model: models[(attempt - 1) % models.count], gateway: ConnectorDiscovery.openRouter(),
                transport: SpriteTransport(client: client)
            )
        }
        return try RunDailyCycle(ballots: ballots, select: makeSelection(model),
                                 investigate: makeWorker(model), refine: refine, agenda: agenda,
                                 hearMotion: hearing, reviewDecrees: review)
    }
    app.asyncCommands.use(SelectTopicCommand(schedule: policy.schedule, makeSelection: makeSelection), as: "select-topic")
    app.asyncCommands.use(InvestigateDueCommand(worker: makeWorker), as: "investigate-due")
    app.asyncCommands.use(cycle, as: "daily-cycle")
    registerCommunications(app, settings: communications)
}

struct CommunicationSettings: Sendable {
    var channel: String? = Environment.get("MUA_BUFFER_CHANNEL_ID")
    var mode: String? = Environment.get("MUA_BUFFER_MODE")
    var origin: PublicOrigin? = .configured

    // Invalid settings disable public delivery without blocking the daily cycle.
    var noticeTarget: NoticeTarget? {
        guard let channel, BufferDestination.validChannelID(channel) else { return nil }
        let allowed = (try? CommunicationMode(setting: mode, origin: origin)) ?? .draft
        return NoticeTarget(channel: channel, mode: allowed)
    }
}

private func registerCommunications(_ app: Application, settings: CommunicationSettings) {
    let register = FluentPublishedDecreeReader(database: app.db)
    let store = FluentGazetteStore(database: app.db)
    let makeOffice: @Sendable (CommunicationMode, String?) throws -> PrepareCommunications = {
        [client = app.http.client.shared] mode, model in
        guard let channel = settings.channel,
              let discovery = Environment.get("MUA_BUFFER_DISCOVERY") else {
            throw CommunicationError.invalidConfiguration
        }
        let transport = SpriteTransport(client: client)
        let buffer = try BufferDestination(channelID: channel, discovery: discovery, transport: transport)
        let schedule = try GazetteSchedule(setting: Environment.get("MUA_GAZETTE_DAILY_LIMIT"))
        let outbox = FluentCommunicationOutbox(database: app.db, schedule: schedule)
        let gazette = model.map { id in
            SelectGazette(schedule: schedule, store: store) {
                try OpenRouterGazetteEditor(model: id, gateway: ConnectorDiscovery.openRouter(), transport: transport)
            }
        }
        return PrepareCommunications(
            outbox: outbox, destination: buffer, register: register,
            gazette: gazette, origin: settings.origin,
            mode: mode, verifyRecord: PublicRecordCheck(send: transport.send).verify
        )
    }
    // The original operator command stays draft-only, even in a publishing environment.
    app.asyncCommands.use(CommunicationsCommand(help: "Save the Gazette as a Buffer draft.") { model in
        try makeOffice(.draft, model)
    }, as: "draft-communications")
    app.asyncCommands.use(CommunicationsCommand(help: "Dispatch the Gazette using the configured Buffer mode.") { model in
        try makeOffice(CommunicationMode(setting: settings.mode, origin: settings.origin), model)
    }, as: "dispatch-communications")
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
