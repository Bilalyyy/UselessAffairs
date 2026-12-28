import Vapor

struct OpenConsultationCommand: AsyncCommand {
    struct Signature: CommandSignature {
        @Option(name: "day", help: "Edition number from the MUA reference. Defaults to the current edition.")
        var day: Int?
    }

    let help = "Open a ballot on a completed shortlist or inspect its existing result."
    let policy: ConsultationPolicy
    let open: @Sendable (Int, ConsultationPolicy) async throws -> Consultation

    func run(using context: CommandContext, signature: Signature) async throws {
        let day = try signature.day ?? policy.schedule.window(at: Date().timeIntervalSince1970).day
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
        let seconds = Environment.get("PUBLIC_CONSULTATION_DURATION_SECONDS")
        // Existing full-day installations move to a fixed deadline. Preserve
        // shorter demos and multi-day ballots unless an explicit mode is set.
        let defaultMode = seconds == nil || seconds == "86400" ? "paris" : "duration"
        guard let schedule = BallotSchedule(rawValue: Environment.get("PUBLIC_CONSULTATION_SCHEDULE") ?? defaultMode)
        else { throw ConsultationError.configuration }
        return try Self(
            enabled: Environment.get("PUBLIC_CONSULTATION_ENABLED"), duration: seconds,
            firstDuration: Environment.get("PUBLIC_CONSULTATION_FIRST_DURATION_SECONDS"), schedule: schedule
        )
    }
}
