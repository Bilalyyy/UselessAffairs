import Vapor

struct CommunicationsCommand: AsyncCommand {
    struct Signature: CommandSignature {
        @Option(name: "openrouter", help: "Free editor model. Omit to deliver an existing selection only.")
        var model: String?
    }
    let help: String
    let makeOffice: @Sendable (String?) throws -> PrepareCommunications

    func run(using context: CommandContext, signature: Signature) async throws {
        let office = try makeOffice(signature.model)
        let report = try await office()
        context.console.info("Communications drafted: \(report.drafted).")
        if report.submitted > 0 {
            context.console.info("Communications submitted to Buffer: \(report.submitted).")
        }
        if report.deferred > 0 {
            context.console.warning("Check the channel and public record. Communications deferred: \(report.deferred).")
        }
        if let event = report.unconfirmed {
            context.console.warning("Unconfirmed delivery for \(event.key). Check Buffer before any manual retry.")
        }
    }
}
