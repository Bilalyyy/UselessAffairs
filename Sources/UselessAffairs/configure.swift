import Fluent
import Leaf
import Vapor

func configure(_ app: Application) async throws {
    try await configureDatabase(app)
    app.http.client.configuration.redirectConfiguration = .disallow

    registerInvestigationCommand(app)
    registerTopicSelectionCommand(app)
    registerDueInvestigationCommand(app)

    app.views.use(.leaf)
    app.middleware.use(FileMiddleware(publicDirectory: app.directory.publicDirectory))

    try registerConsultations(app)
    try registerDecreeRoutes(app)
}

private func registerConsultations(_ app: Application) throws {
    let consultations = FluentConsultations(database: app.db)
    let secure = app.environment != .development && app.environment != .testing
    app.asyncCommands.use(OpenConsultationCommand(open: consultations.open), as: "consult")
    try app.register(collection: ConsultationViewController(reader: consultations, secure: secure))
    try app.register(collection: VoteActionController(reader: consultations, writer: consultations, secure: secure))
}

private func registerDecreeRoutes(_ app: Application) throws {
    let reader = FluentPublishedDecreeReader(database: app.db)
    let register = ReadDecreeRegister(reader: reader)
    try app.register(collection: DecreeRegisterViewController(readRegister: register))
}
