import Fluent
import Foundation
import Logging

struct FluentInvestigationDiagnostics: Sendable {
    let database: any Database
    var logger = Logger(label: "ministry.investigations")
    static let retention = 200

    func record(_ incident: InvestigationDiagnostics.Incident, error: any Error) async {
        let cause = incident.evidenceIssue?.rawValue ?? Self.classify(error)
        let timestamp = Date().timeIntervalSince1970
        logger.warning("Investigation interrupted", metadata: [
            "stage": "\(incident.stage.rawValue)", "cause": "\(cause)", "action": "\(incident.action?.rawValue ?? "-")",
            "day": "\(incident.day.map(String.init) ?? "-")", "step": "\(incident.step.map(String.init) ?? "-")",
            "planner": "\(incident.planner.map(String.init) ?? "-")", "switching_model": "\(incident.switchingModel)"
        ])
        do {
            // Independent of the failed transaction, with no foreign key to an
            // investigation that might not yet have been successfully created.
            try await sqliteTransaction(on: database) { db in
                let row = InvestigationIncidentRecord()
                row.recordedAt = timestamp
                row.day = incident.day
                row.step = incident.step
                row.planner = incident.planner
                row.action = incident.action?.rawValue
                row.stage = incident.stage.rawValue
                row.cause = cause
                row.switchingModel = incident.switchingModel
                try await row.create(on: db)
                let cutoff = try row.requireID() - Self.retention
                if cutoff > 0 {
                    try await InvestigationIncidentRecord.query(on: db).filter(\.$id <= cutoff).delete()
                }
            }
        } catch {
            // Neither database errors nor arbitrary error descriptions are safe to print.
            logger.error("Could not persist investigation incident")
        }
    }

    private static func classify(_ error: any Error) -> String {
        switch error {
        case let error as ConnectorError:
            switch error {
            case .gatewayStatus(let status): return (100...599).contains(status) ? "http_\(status)" : "gatewayStatus"
            case .connectorUnavailable: return "connectorUnavailable"
            case .unsupportedGateway: return "unsupportedGateway"
            case .freeModelRequired: return "freeModelRequired"
            case .requestTooLarge: return "requestTooLarge"
            case .transportFailure: return "transportFailure"
            case .invalidResponse: return "invalidResponse"
            case .invalidToolCall: return "invalidToolCall"
            case .outputLimitReached: return "outputLimitReached"
            }
        case let error as InvestigationError:
            switch error {
            case .invalidQuota: return "invalidQuota"
            case .searchBudgetExceeded: return "searchBudgetExceeded"
            case .invalidPlan: return "invalidPlan"
            case .invalidAction: return "invalidAction"
            case .invalidQuestion: return "invalidQuestion"
            case .invalidObservations: return "invalidObservations"
            case .noObservations: return "noObservations"
            case .stepLimitReached: return "stepLimitReached"
            case .toolLimitReached: return "toolLimitReached"
            case .caseBudgetExceeded: return "caseBudgetExceeded"
            case .modelBudgetExceeded: return "modelBudgetExceeded"
            case .executionTimedOut: return "executionTimedOut"
            case .plannerTimedOut: return "plannerTimedOut"
            case .alreadyRunning: return "alreadyRunning"
            case .leaseLost: return "leaseLost"
            case .invalidCheckpoint: return "invalidCheckpoint"
            }
        case is ConsultationError: return "consultationError"
        case is CancellationError: return "cancelled"
        case is DecodingError: return "decodingError"
        case is any DatabaseError: return "databaseError"
        default: return "unknown"
        }
    }
}
