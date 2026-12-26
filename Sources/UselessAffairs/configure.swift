import Fluent
import FluentSQLiteDriver
import Foundation
import Leaf
import Vapor

func configure(_ app: Application) async throws {
    if app.environment == .testing {
        app.databases.use(.sqlite(.memory), as: .sqlite)
    } else {
        let directory = URL(fileURLWithPath: app.directory.workingDirectory)
            .appendingPathComponent("runtime/data", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("ministry.sqlite").path
        app.databases.use(.sqlite(.file(path)), as: .sqlite)
    }
    app.migrations.add(CreatePublishedDecrees())
    app.migrations.add(CreateInvestigations())
    app.migrations.add(AddInvestigationUsage())
    app.migrations.add(CreateResearchBudgets())
    app.migrations.add(CreateTopicEditions())
    app.migrations.add(CreateConsultations())

    if app.environment == .development {
        try await app.autoMigrate()
    }

    let store = FluentInvestigationStore(database: app.db)
    app.http.client.configuration.redirectConfiguration = .disallow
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
        guard let discovery = Environment.get("MUA_SPRITE_DISCOVERY") else {
            throw ConnectorError.connectorUnavailable
        }
        let transport = SpriteTransport(client: client)
        let search: TavilySearch?
        if tavily {
            guard let data = Environment.get("MUA_TAVILY_DISCOVERY") else {
                throw ConnectorError.connectorUnavailable
            }
            search = try TavilySearch(discovery: data, transport: transport)
        } else {
            search = nil
        }
        let planner = try OpenRouterPlanner(
            model: model, connector: SpriteGateway(discovery: discovery),
            transport: transport, research: tavily
        )
        limits.maximumModelUsage = OpenRouterPlanner.caseAllowance
        if tavily {
            // Intake and a final decision surround one pair of checkpoints per search.
            limits.maximumModelUsage = OpenRouterPlanner.researchAllowance
            limits.maximumToolCalls = ResearchBudget.maximumCredits
            limits.maximumSteps = 2 + 2 * WebResearchMission.maximumSearches
        }
        let connected = Investigation(
            id: "\(sample.id)-openrouter-\(planner.model)\(search == nil ? "" : ":tavily")", question: sample.question,
            source: sample.source, observations: sample.observations, method: sample.method,
            webEnabled: search == nil ? nil : true, objection: sample.objection
        )
        return (RunInvestigation(planner: planner, store: store, limits: limits, webSearch: search), connected)
    }
    app.asyncCommands.use(command, as: "investigate")

    let editions = FluentTopicStore(database: app.db)
    let select = SelectTopicCommand { [client = app.http.client.shared] model in
        guard let router = Environment.get("MUA_SPRITE_DISCOVERY"),
              let tavily = Environment.get("MUA_TAVILY_DISCOVERY") else { throw ConnectorError.connectorUnavailable }
        let transport = SpriteTransport(client: client)
        return try SelectDailyTopics(
            store: editions,
            desk: OpenRouterEditorialDesk(model: model, gateway: SpriteGateway(discovery: router), transport: transport),
            search: TavilySearch(discovery: tavily, transport: transport)
        )
    }
    app.asyncCommands.use(select, as: "select-topic")

    app.views.use(.leaf)
    app.middleware.use(FileMiddleware(publicDirectory: app.directory.publicDirectory))

    let consultations = FluentConsultations(database: app.db)
    let secure = app.environment != .development && app.environment != .testing
    app.asyncCommands.use(OpenConsultationCommand(open: consultations.open), as: "consult")
    try app.register(collection: ConsultationViewController(reader: consultations, secure: secure))
    try app.register(collection: VoteActionController(reader: consultations, writer: consultations, secure: secure))

    let reader = FluentPublishedDecreeReader(database: app.db)
    let register = ReadDecreeRegister(reader: reader)
    try app.register(collection: DecreeRegisterViewController(readRegister: register))
}
