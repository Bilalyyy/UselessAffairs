import Vapor

struct InvestigateCommand: AsyncCommand {
    struct Signature: CommandSignature {
        @Flag(name: "one-step", help: "Stop after committing one new action.")
        var oneStep: Bool
    }

    let help = "Start or resume the offline sample investigation without publishing a decree."
    let investigate: RunInvestigation
    let investigation: Investigation

    func run(using context: CommandContext, signature: Signature) async throws {
        let console = context.console
        console.info("Offline simulation — synthetic data, no publication")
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
        if let ranking = report.progress.ranking {
            console.print("Maximum hyphens: \(ranking.maximum)")
            let label = ranking.leaders.count == 1 ? "Leader" : "Joint leaders"
            console.print("\(label): \(ranking.leaders.joined(separator: ", "))")
        }
        console.info(report.progress.isComplete ? "Case complete." : "Checkpoint saved. Run investigate to resume.")
    }
}
