import Fluent
import Leaf
import Vapor

func configure(_ app: Application) async throws {
    let scheduleFile = app.environment == .testing ? nil : URL(fileURLWithPath: app.directory.workingDirectory)
        .appendingPathComponent("runtime/consultation-schedule")
    try await configure(app, policy: ConsultationPolicy.fromEnvironment(scheduleFile: scheduleFile))
}

func configure(_ app: Application, policy: ConsultationPolicy) async throws {
    try await configureDatabase(app)
    app.http.client.configuration.redirectConfiguration = .disallow

    registerInvestigationCommand(app)

    app.views.use(.leaf)
    // Revalidate stable asset URLs with ETags so shared and feature styles stay in sync.
    app.middleware.use(FileMiddleware(publicDirectory: app.directory.publicDirectory, cachePolicy: .noCache))

    let sessions = policy.schedule == .sessions
    let replays = sessions ? try registerParliament(app) : ReplayLinks(reader: nil)
    try registerConsultations(app, policy: policy, replays: replays)
    try registerPublicRecords(app, sessions: sessions, replays: replays)
}

private func registerConsultations(_ app: Application, policy: ConsultationPolicy, replays: ReplayLinks) throws {
    let communications = CommunicationSettings()
    let consultations = FluentConsultations(database: app.db)
    registerDailyCommands(app, ballots: consultations, policy: policy, communications: communications)
    let secure = app.environment != .development && app.environment != .testing
    app.asyncCommands.use(OpenConsultationCommand(policy: policy, open: consultations.open), as: "consult")
    let cases = FluentConsultationCaseReader(database: app.db)
    var views = ConsultationViewController(reader: consultations, cases: cases, secure: secure, replays: replays)
    if policy.schedule == .sessions {
        views.galleryAccess = FluentParliament(database: app.db).galleryAccess
    }
    try app.register(collection: views)
    try app.register(collection: VoteActionController(reader: consultations, writer: consultations, secure: secure))
}

private func registerPublicRecords(_ app: Application, sessions: Bool, replays: ReplayLinks) throws {
    if let origin = PublicOrigin.configured {
        let index = FluentPublicRecordIndex(database: app.db)
        try app.register(collection: SiteMapViewController(origin: origin, records: index))
    }
    try app.register(collection: LegalViewController())
    let reader = FluentPublishedDecreeReader(database: app.db)
    let treasury = FluentTreasury(database: app.db)
    app.asyncCommands.use(TreasuryCommand(reader: treasury), as: "treasury")
    try app.register(collection: TreasuryViewController(readStatement: ReadMonthlyStatement(reader: treasury)))
    let ministry = ReadMinistry(
        decrees: reader, ballots: FluentClosedBallotReader(database: app.db), treasury: treasury
    )
    var home = MinistryViewController(ministry: ministry, replays: replays)
    if sessions {
        home.sittings = FluentSittingReader(database: app.db)
        home.galleryAccess = FluentParliament(database: app.db).galleryAccess
    }
    try app.register(collection: home)
    let register = ReadDecreeRegister(reader: reader, treasury: treasury)
    let citizens = FluentCitizenRegister(database: app.db)
    try app.register(collection: DecreeRegisterViewController(
        readRegister: register, citizens: citizens, reviews: FluentReviewDocket(database: app.db),
        accepting: sessions, replays: replays
    ))
    if sessions {
        app.storage[SessionLayout.self] = true
        try app.register(collection: SittingViewController(reader: FluentSittingReader(database: app.db)))
        try app.register(collection: CitizenActionController(writer: citizens, origin: .configured))
    }
}
