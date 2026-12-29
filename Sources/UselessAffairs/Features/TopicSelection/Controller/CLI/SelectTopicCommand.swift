import Vapor

struct SelectTopicCommand: AsyncCommand {
    struct Signature: CommandSignature {
        @Option(name: "openrouter", help: "Free tool-calling model for the editorial desk.")
        var model: String?

        @Flag(name: "one-step", help: "Commit one editorial checkpoint and exit.")
        var oneStep: Bool
    }

    let help = "Prepare the current ranked ballot without opening a vote or publishing a decree."
    let schedule: BallotSchedule
    let makeSelection: @Sendable (String) throws -> SelectDailyTopics

    func run(using context: CommandContext, signature: Signature) async throws {
        guard let model = signature.model else { throw ConnectorError.freeModelRequired }
        let window = try schedule.window(at: Date().timeIntervalSince1970)
        let day = window.day
        let result = try await makeSelection(model)(day: day, oneStep: signature.oneStep)
        guard let ids = result.shortlist else {
            context.console.info("Editorial checkpoint saved.")
            return
        }
        context.console.print("Proposed matters for " + Date(timeIntervalSince1970: window.end).ISO8601Format())
        if ids.isEmpty { context.console.print("No matter qualified.") }
        for id in ids {
            guard let topic = result.topic(for: id) else { throw EditorialError.staleEdition }
            context.console.print("MUA-\(day)-\(id)  \(topic.question)")
        }
    }
}
