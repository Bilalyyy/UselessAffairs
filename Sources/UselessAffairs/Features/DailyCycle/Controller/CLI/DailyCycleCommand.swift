import Vapor

struct DailyCycleCommand: AsyncCommand {
    struct Signature: CommandSignature {
        @Option(name: "openrouter", help: "Free tool-calling model for selection and investigation.")
        var model: String?
    }

    let help = "Advance the scheduled ballot and process one due investigation."
    let policy: ConsultationPolicy
    let maintainArchive: @Sendable () async throws -> Void
    let makeCycle: @Sendable (String) throws -> RunDailyCycle

    func run(using context: CommandContext, signature: Signature) async throws {
        guard let model = signature.model else { throw ConnectorError.freeModelRequired }
        let cycle = try makeCycle(model)
        let result = try await cycle(policy: policy)
        // A maintenance failure must not turn a completed vote or decree into a failed run.
        do {
            try await maintainArchive()
        } catch {
            try Task.checkCancellation()
            context.console.warning("Editorial archive maintenance deferred until the next wake.")
        }
        if let item = result.appointment {
            context.console.print("Sitting \(item.calledIn ?? item.bookedFor) · \(item.procedure.rawValue) for decree \(item.publicationID).")
        }
        switch result.hearing {
        case .sealed: context.console.info("Citizen ruling reserved for the close of the sitting.")
        case .published: context.console.info("Citizen order entered in the register.")
        case .deferred: context.console.warning("Citizen hearing deferred until a later wake.")
        case .unresolved: context.console.warning("Citizen hearing closed without an order. Check the connector and model limits.")
        case nil: break
        }
        switch result.review {
        case .sealed: context.console.info("Review reserved for the close of the sitting.")
        case .published: context.console.info("Ex officio order entered in the register.")
        case .noGrounds: context.console.print("Ex officio examination found no grounds for intervention.")
        case .deferred: context.console.warning("Ex officio examination deferred until a later wake.")
        case .unresolved: context.console.warning("Ex officio examination closed without a decision.")
        case nil: break
        }
        switch result.ballot {
        case .reserved(let slot): context.console.print("Sitting \(slot) reserved for a pending matter.")
        case .deferred(let slot): context.console.print("Sitting \(slot) deferred pending time or funds.")
        case .existing(let day): context.console.print("Consultation \(day) already recorded.")
        case .waiting(let day): context.console.print("Waiting for consultation \(day) to close.")
        case .selecting(let day): context.console.print("Selection \(day) is in progress.")
        case .noCandidates(let day): context.console.print("No qualifying matters for edition \(day).")
        case .incomplete(let day, let count):
            context.console.print("Edition \(day) has only \(count) distinct admissible matters. No poll opened.")
        case .opened(let day): context.console.info("Consultation ready /consultations/\(day)")
        case .dayChanged: context.console.print("Edition changed. Selection deferred to the next wake.")
        }
        if let report = result.investigation {
            context.console.info("Investigation advanced for \(report.investigation.id).")
        }
        if let outcome = result.refinement {
            context.console.info("Reserve refinement: \(outcome.rawValue).")
        } else if result.refinementFailed {
            context.console.warning("Reserve refinement interrupted. Original matter preserved.")
        }
    }
}
