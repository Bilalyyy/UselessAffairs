import Vapor

struct DraftCommunicationsCommand: AsyncCommand {
    struct Signature: CommandSignature {}
    let help = "Save pending public notices as LinkedIn drafts in Buffer."
    let makeOffice: @Sendable () throws -> PrepareCommunications

    func run(using context: CommandContext, signature: Signature) async throws {
        let office = try makeOffice()
        let report = try await office()
        context.console.info("Communications drafted: \(report.drafted).")
        if let event = report.unconfirmed {
            context.console.warning("Unconfirmed draft for \(event.key). Check Buffer before any manual retry.")
        }
    }
}
