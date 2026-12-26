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
    let agent = RunInvestigation(planner: OfflineInvestigationPlanner(), store: store, limits: InvestigationLimits())
    app.asyncCommands.use(InvestigateCommand(investigate: agent, investigation: .sample), as: "investigate")

    app.views.use(.leaf)
    app.middleware.use(FileMiddleware(publicDirectory: app.directory.publicDirectory))

    let reader = FluentPublishedDecreeReader(database: app.db)
    let register = ReadDecreeRegister(reader: reader)
    try app.register(collection: DecreeRegisterViewController(readRegister: register))
}
