import Vapor

struct RecordParliamentCommand: AsyncCommand {
    struct Signature: CommandSignature {}
    let help = "Record one completed sitting using the local voice engine."
    let makeRecorder: @Sendable () throws -> RecordParliament

    func run(using context: CommandContext, signature: Signature) async throws {
        if try await makeRecorder().run() {
            context.console.print("The parliamentary recording has been filed.")
        }
    }
}
