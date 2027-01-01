import Fluent
import FluentSQLiteDriver
import Foundation
import Vapor

func configureDatabase(_ app: Application) async throws {
    try configureSQLite(app)
    registerMigrations(app)

    // Production deployments and tests control when migrations run.
    if app.environment == .development {
        try await app.autoMigrate()
    }
}

private func configureSQLite(_ app: Application) throws {
    if app.environment == .testing {
        app.databases.use(.sqlite(.memory), as: .sqlite)
    } else {
        let directory = URL(fileURLWithPath: app.directory.workingDirectory)
            .appendingPathComponent("runtime/data", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("ministry.sqlite").path
        app.databases.use(.sqlite(.file(path)), as: .sqlite)
    }
}

// Keep registration in upgrade order, including migrations from other features.
func registerMigrations(_ app: Application) {
    app.migrations.add(CreatePublishedDecrees())
    app.migrations.add(CreateInvestigations())
    app.migrations.add(AddInvestigationUsage())
    app.migrations.add(CreateResearchBudgets())
    app.migrations.add(CreateTopicEditions())
    app.migrations.add(CreateConsultations())
    app.migrations.add(CreateConsultationSchedule())
    app.migrations.add(AddDecreeContent())
    app.migrations.add(CreateTreasuryEntries())
    app.migrations.add(CreateCivicCharges())
    app.migrations.add(CreateReserveRefinements())
    app.migrations.add(CreateInvestigationIncidents())
    app.migrations.add(CreatePublicCommunications())
    app.migrations.add(AddCommunicationDelivery())
    app.migrations.add(CreateSessionAppointments())
    app.migrations.add(CreateOpenDecisionDays())
    app.migrations.add(AddTopicArchiveStage())
    app.migrations.add(CreateCitizenFilings())
    app.migrations.add(CreateMinisterialReviews())
    app.migrations.add(AddReviewRejection())
    app.migrations.add(AddSittingPublication())
    app.migrations.add(AddCaseSuspension())
    app.migrations.add(AddRelatedReviewRevision())
    app.migrations.add(CreateGazetteEditions())
    app.migrations.add(CreateDecreeSearch())
    app.migrations.add(CreateParliamentaryBroadcasts())
    app.migrations.add(CreateParliamentaryRecordings())
    app.migrations.add(CreateRecordingAttempts())
    app.migrations.add(CreateTopicIndex())
}
