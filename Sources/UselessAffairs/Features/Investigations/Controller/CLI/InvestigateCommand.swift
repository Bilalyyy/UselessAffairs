import Vapor

struct InvestigateCommand: AsyncCommand {
    enum Selection: Sendable {
        case hyphens, disputed, umbrellas
        case question(String, observations: [String])
    }
    private enum CommandError: Error { case invalidSample }

    struct Signature: CommandSignature {
        @Flag(name: "one-step", help: "Stop after one decision and its evidence checkpoint.")
        var oneStep: Bool

        @Flag(name: "disputed", help: "Review a separate case with conflicting hyphen conventions.")
        var disputed: Bool

        @Option(name: "sample", help: "Select hyphens (default) or umbrellas.")
        var sample: String?

        @Option(name: "question", help: "Assess a public, non-sensitive question and propose an investigation.")
        var question: String?

        @Option(name: "observations", help: "A JSON array of strings, one observation per entry.")
        var observations: String?

        @Flag(name: "tavily", help: "Allow public searches for a question with OpenRouter.")
        var tavily: Bool

        @Option(name: "openrouter", help: "Use a specific owner/model:free through the Sprite connector.")
        var openRouter: String?
    }

    let help = "Start or resume an investigation without publishing a decree."
    let makeInvestigation: @Sendable (String?, Selection, Bool) throws -> (RunInvestigation, Investigation)

    func run(using context: CommandContext, signature: Signature) async throws {
        let console = context.console
        guard !signature.tavily || (signature.openRouter != nil && signature.question != nil) else {
            console.error("--tavily requires --openrouter and --question.")
            throw InvestigationError.invalidQuestion
        }
        let selection: Selection
        if let question = signature.question {
            guard signature.sample == nil, !signature.disputed else { throw CommandError.invalidSample }
            var observations: [String] = []
            if let json = signature.observations {
                guard json.utf8.count <= 65_536,
                      let values = try? JSONDecoder().decode([String].self, from: Data(json.utf8)) else {
                    throw InvestigationError.invalidObservations
                }
                observations = values
            }
            selection = .question(question, observations: observations)
        } else {
            guard signature.observations == nil else { throw InvestigationError.invalidQuestion }
            switch (signature.sample ?? "hyphens", signature.disputed) {
            case ("hyphens", false): selection = .hyphens
            case ("hyphens", true): selection = .disputed
            case ("umbrellas", false): selection = .umbrellas
            default: throw CommandError.invalidSample
            }
        }
        let (investigate, investigation) = try makeInvestigation(signature.openRouter, selection, signature.tavily)
        let mode = signature.openRouter == nil ? "Offline rules" : "OpenRouter via Fly Sprites"
        console.info("\(mode) — no publication")
        let report: InvestigationReport
        do {
            report = try await investigate(investigation, oneStep: signature.oneStep)
        } catch InvestigationError.alreadyRunning {
            console.info("Another worker holds the case lease. Retry after it expires.")
            return
        } catch let error as InvestigationError {
            switch error {
            case .executionTimedOut, .plannerTimedOut:
                console.warning("Time limit reached. Run investigate to resume from the last checkpoint.")
            case .searchBudgetExceeded:
                console.warning("No search credits available today. Resume after the next UTC budget refresh.")
            case .modelBudgetExceeded, .caseBudgetExceeded, .toolLimitReached, .stepLimitReached:
                console.warning("Case budget exhausted. Review the limits before retrying.")
            case .leaseLost:
                console.warning("Case lease lost. This worker has stopped.")
            default:
                break
            }
            throw error
        }
        console.print("Case: \(report.investigation.id)")
        console.print(report.investigation.question)
        console.print("Source: \(report.investigation.source)")
        for (index, action) in report.progress.actions.enumerated() {
            let status = index < report.previousStepCount ? "restored" : "committed"
            console.print("Step \(index + 1): \(action.rawValue) (\(status))")
        }
        for line in report.findings { console.print(line) }
        if let assessment = report.progress.assessment, assessment.verdict == .admit {
            if assessment.tools.isEmpty {
                console.info("No compatible method. No finding issued.")
                return
            }
            if !assessment.usesWeb && report.investigation.observations.isEmpty {
                console.info("Evidence required. Submit the question with --observations to open a sourced case.")
                return
            }
        }
        console.info(report.progress.isComplete ? "Case complete." : "Checkpoint saved. Run investigate to resume.")
    }
}
