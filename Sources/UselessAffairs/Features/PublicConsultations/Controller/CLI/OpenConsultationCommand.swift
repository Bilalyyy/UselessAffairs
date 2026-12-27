import Vapor

struct OpenConsultationCommand: AsyncCommand {
    struct Signature: CommandSignature {
        @Option(name: "day", help: "Selection day from the MUA reference. Defaults to today's UTC day number.")
        var day: Int?
    }

    let help = "Open a ballot on a completed shortlist or inspect its existing result."
    let open: @Sendable (Int, ConsultationPolicy) async throws -> Consultation

    func run(using context: CommandContext, signature: Signature) async throws {
        let policy = try ConsultationPolicy.fromEnvironment()
        let day = signature.day ?? Int(Date().timeIntervalSince1970 / 86400)
        let poll = try await open(day, policy)
        context.console.print("Public consultation /consultations/\(day)")
        if let report = poll.report(at: Date().timeIntervalSince1970) {
            context.console.print("Selected matter MUA-\(day)-\(report.winner.id) — \(report.reason)")
        } else {
            context.console.print("Closes at \(Date(timeIntervalSince1970: poll.closes).ISO8601Format())")
        }
    }
}

extension ConsultationPolicy {
    static func fromEnvironment() throws -> Self {
        try Self(
            enabled: Environment.get("PUBLIC_CONSULTATION_ENABLED"),
            duration: Environment.get("PUBLIC_CONSULTATION_DURATION_SECONDS"),
            firstDuration: Environment.get("PUBLIC_CONSULTATION_FIRST_DURATION_SECONDS")
        )
    }
}
