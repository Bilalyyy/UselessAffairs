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

    let store = FluentInvestigationStore(database: app.db)
    app.http.client.configuration.redirectConfiguration = .disallow
    let command = InvestigateCommand { [client = app.http.client.shared] model in
        guard let model else {
            return (RunInvestigation(planner: OfflineInvestigationPlanner(), store: store, limits: .init()), .sample)
        }
        guard let discovery = Environment.get("MUA_SPRITE_DISCOVERY") else {
            throw OpenRouterError.connectorUnavailable
        }
        let planner = try OpenRouterPlanner(
            model: model, connector: SpriteOpenRouterConnector(discovery: discovery),
            transport: OpenRouterTransport(client: client)
        )
        let limits = InvestigationLimits(maximumModelUsage: OpenRouterPlanner.caseAllowance)
        let sample = Investigation.sample
        let connected = Investigation(
            id: "\(sample.id)-openrouter-\(planner.model)", question: sample.question,
            source: sample.source, names: sample.names
        )
        return (RunInvestigation(planner: planner, store: store, limits: limits), connected)
    }
    app.asyncCommands.use(command, as: "investigate")

    app.views.use(.leaf)
    app.middleware.use(FileMiddleware(publicDirectory: app.directory.publicDirectory))

    let reader = FluentPublishedDecreeReader(database: app.db)
    let register = ReadDecreeRegister(reader: reader)
    try app.register(collection: DecreeRegisterViewController(readRegister: register))
}
