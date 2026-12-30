import Vapor

struct InvestigateDueCommand: AsyncCommand {
    struct Signature: CommandSignature {
        @Option(name: "openrouter", help: "Free tool-calling model for the winning case.")
        var model: String?

        @Flag(name: "one-step", help: "Pause after one new decision and its evidence checkpoint.")
        var oneStep: Bool
    }

    let help = "Start or resume one closed consultation. Publish its final decree."
    let worker: @Sendable (String) -> RunDueInvestigation

    func run(using context: CommandContext, signature: Signature) async throws {
        guard let model = signature.model else { throw ConnectorError.freeModelRequired }
        guard let report = try await worker(model)(oneStep: signature.oneStep) else {
            context.console.info("No investigation steps required.")
            return
        }
        context.console.info("Case \(report.investigation.id) — \(report.investigation.source)")
        context.console.info(report.progress.isComplete ? "Investigation complete. The register follows the publication schedule." : "Checkpoint saved.")
    }
}
