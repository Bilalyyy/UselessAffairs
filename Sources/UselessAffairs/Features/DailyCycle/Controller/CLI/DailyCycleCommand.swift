import Vapor

struct DailyCycleCommand: AsyncCommand {
    struct Signature: CommandSignature {
        @Option(name: "openrouter", help: "Free tool-calling model for selection and investigation.")
        var model: String?
    }

    let help = "Advance today's ballot and process one due investigation."
    let policy: ConsultationPolicy
    let makeCycle: @Sendable (String) throws -> RunDailyCycle

    func run(using context: CommandContext, signature: Signature) async throws {
        guard let model = signature.model else { throw ConnectorError.freeModelRequired }
        let cycle = try makeCycle(model)
        let result = try await cycle(policy: policy)
        switch result.ballot {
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
            context.console.info("Decree published for \(report.investigation.id).")
        }
        if let outcome = result.refinement {
            context.console.info("Reserve refinement: \(outcome.rawValue).")
        } else if result.refinementFailed {
            context.console.warning("Reserve refinement interrupted. Original matter preserved.")
        }
    }
}
