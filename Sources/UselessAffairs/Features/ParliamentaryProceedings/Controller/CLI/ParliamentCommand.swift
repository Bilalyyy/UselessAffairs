import Vapor

struct ParliamentCommand: AsyncCommand {
    struct Signature: CommandSignature {
        @Option(name: "openrouter", help: "Free tool-calling model for the parliamentary broadcast.")
        var model: String?
    }

    let help = "Prepare one independent debate for the current public question."
    let makeSession: @Sendable (String) throws -> ConveneParliament

    func run(using context: CommandContext, signature: Signature) async throws {
        guard let model = signature.model else { throw ConnectorError.freeModelRequired }
        let filed = try await makeSession(model).run()
        context.console.print(filed ? "The House is in session." : "No new sitting of the House.")
    }
}
