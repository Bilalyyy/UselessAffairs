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
    let command = InvestigateCommand { [client = app.http.client.shared] model, selection in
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
            throw OpenRouterError.connectorUnavailable
        }
        let planner = try OpenRouterPlanner(
            model: model, connector: SpriteOpenRouterConnector(discovery: discovery),
            transport: OpenRouterTransport(client: client)
        )
        limits.maximumModelUsage = OpenRouterPlanner.caseAllowance
        let connected = Investigation(
            id: "\(sample.id)-openrouter-\(planner.model)", question: sample.question,
            source: sample.source, observations: sample.observations, method: sample.method, objection: sample.objection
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
