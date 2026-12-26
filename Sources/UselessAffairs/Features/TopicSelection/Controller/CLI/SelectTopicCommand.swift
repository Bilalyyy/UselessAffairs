import Vapor

struct SelectTopicCommand: AsyncCommand {
    struct Signature: CommandSignature {
        @Option(name: "openrouter", help: "Free tool-calling model for the editorial desk.")
        var model: String?

        @Flag(name: "one-step", help: "Commit one editorial checkpoint and exit.")
        var oneStep: Bool
    }

    let help = "Prepare tomorrow's ranked ballot without opening a vote or publishing a decree."
    let makeSelection: @Sendable (String) throws -> SelectDailyTopics

    func run(using context: CommandContext, signature: Signature) async throws {
        guard let model = signature.model else { throw ConnectorError.freeModelRequired }
        let day = Int(Date().timeIntervalSince1970 / 86400)
        let result = try await makeSelection(model)(day: day, oneStep: signature.oneStep)
        guard let ids = result.shortlist else {
            context.console.info("Editorial checkpoint saved.")
            return
        }
        context.console.print("Proposed matters for " + Date(timeIntervalSince1970: Double(day + 1) * 86400).ISO8601Format())
        if ids.isEmpty { context.console.print("No matter qualified.") }
        for id in ids {
            context.console.print("MUA-\(day)-\(id)  \(result.topics[id].question)")
        }
    }
}
