import Vapor

struct InvestigateCommand: AsyncCommand {
    enum Sample: Sendable { case hyphens, disputed, umbrellas }
    private enum CommandError: Error { case invalidSample }

    struct Signature: CommandSignature {
        @Flag(name: "one-step", help: "Stop after committing one new action.")
        var oneStep: Bool

        @Flag(name: "disputed", help: "Review a separate case with conflicting hyphen conventions.")
        var disputed: Bool

        @Option(name: "sample", help: "Select hyphens (default) or umbrellas.")
        var sample: String?

        @Option(name: "openrouter", help: "Use a specific owner/model:free through the Sprite connector.")
        var openRouter: String?
    }

    let help = "Start or resume the sample investigation without publishing a decree."
    let makeInvestigation: @Sendable (String?, Sample) throws -> (RunInvestigation, Investigation)

    func run(using context: CommandContext, signature: Signature) async throws {
        let console = context.console
        let sample: Sample
        switch (signature.sample ?? "hyphens", signature.disputed) {
        case ("hyphens", false): sample = .hyphens
        case ("hyphens", true): sample = .disputed
        case ("umbrellas", false): sample = .umbrellas
        default:
            console.error("Choose hyphens or umbrellas. Only hyphens accepts --disputed.")
            throw CommandError.invalidSample
        }
        let (investigate, investigation) = try makeInvestigation(signature.openRouter, sample)
        let mode = signature.openRouter == nil ? "Offline simulation" : "OpenRouter via Fly Sprites"
        console.info("\(mode) — synthetic data, no publication")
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
            case .modelBudgetExceeded, .toolLimitReached, .stepLimitReached:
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
        console.info(report.progress.isComplete ? "Case complete." : "Checkpoint saved. Run investigate to resume.")
    }
}
