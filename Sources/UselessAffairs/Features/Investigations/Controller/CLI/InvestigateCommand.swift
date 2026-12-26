import Vapor

struct InvestigateCommand: AsyncCommand {
    struct Signature: CommandSignature {}

    let help = "Run one offline sample investigation without publishing a decree."
    let investigate: RunInvestigation
    let investigation: Investigation

    func run(using context: CommandContext, signature: Signature) async throws {
        let console = context.console
        console.info("Offline simulation — synthetic data, no publication")
        console.print(investigation.question)
        console.print("Source: \(investigation.source)")
        let report = try await investigate(investigation)
        for (index, action) in report.actions.enumerated() {
            console.print("Step \(index + 1): \(action.rawValue)")
        }
        console.print("Maximum hyphens: \(report.ranking.maximum)")
        let label = report.ranking.leaders.count == 1 ? "Leader" : "Joint leaders"
        console.print("\(label): \(report.ranking.leaders.joined(separator: ", "))")
    }
}
