import Foundation

/// These two motions exhaust the public input. Citizens may initiate review,
/// but cannot supply instructions, evidence, a desired outcome or a ticket.
enum CitizenMotion: String, CaseIterable, Codable, Sendable {
    case appeal, clarification

    var officeName: String {
        switch self {
        case .appeal: "Court of Administrative Appeals"
        case .clarification: "Office of Further Clarification"
        }
    }

    var procedure: Procedure {
        switch self {
        case .appeal: .appeal
        case .clarification: .clarification
        }
    }

    var dispositions: [CitizenAnswer.Disposition] {
        switch self {
        case .appeal: [.affirmed, .varied, .reversed]
        case .clarification: [.clarified]
        }
    }
}

struct CitizenAnswer: Codable, Equatable, Sendable {
    enum Disposition: String, Codable, Sendable { case affirmed, varied, reversed, clarified }

    static let decisionLimit = WebFinding.summaryLimit(forDecree: true)
    static let reasonLimit = WebFinding.reasonLimit

    let disposition: Disposition
    let decision: String
    let reason: String

    func validate(for motion: CitizenMotion) throws {
        guard motion.dispositions.contains(disposition),
              Self.publishable(decision, limit: Self.decisionLimit), Self.publishable(reason, limit: Self.reasonLimit),
              Topic.key(decision) != Topic.key(reason) else { throw InvestigationError.invalidPlan }
    }

    private static func publishable(_ text: String, limit: Int) -> Bool {
        QuestionAssessment.isPlainText(text, maximumBytes: 4 * limit) && text.unicodeScalars.count <= limit
            && text.contains(where: \.isLetter) && !text.contains("://") && !text.contains("@")
            && !text.lowercased().contains("www.") && !text.contains("<") && !text.contains(">")
    }
}

struct CitizenProceeding: Sendable {
    let motion: CitizenMotion
    let bookedFor: Int
    let calledIn: Int?
    let closedAt: Date?
    let answer: CitizenAnswer?
}

protocol CitizenFilingWriter: Sendable {
    func file(_ motion: CitizenMotion, publicationID: Int) async throws -> Appointment
}

protocol CitizenProceedingReader: Sendable {
    func proceedings(for publicationID: Int) async throws -> [CitizenProceeding]
}

struct CitizenBrief: Sendable {
    let ticket: UUID
    let attempt: Int
    let motion: CitizenMotion
    let title: String
    let decree: Decree
}

protocol CitizenDocket: Sendable {
    func next() async throws -> CitizenBrief?
    func reserve(_ brief: CitizenBrief) async throws -> Bool
    /// A nil answer records a terminal failure without inventing a ruling.
    func finish(_ brief: CitizenBrief, answer: CitizenAnswer?) async throws -> Bool
}

protocol CitizenDesk: Sendable {
    func decide(_ brief: CitizenBrief) async throws -> CitizenAnswer
}

struct HearCitizenMotion: Sendable {
    static let maximumAttempts = 3
    let docket: any CitizenDocket
    let makeDesk: @Sendable (Int) throws -> any CitizenDesk

    enum Outcome: Sendable { case published, deferred, unresolved }

    /// Reserve at most one free model call per wake. Crashed attempts count towards
    /// the ceiling, including a crash after sending the last request.
    func callAsFunction() async throws -> Outcome? {
        guard let brief = try await docket.next() else { return nil }
        if brief.attempt > Self.maximumAttempts {
            return try await docket.finish(brief, answer: nil) ? .unresolved : nil
        }
        let desk = try makeDesk(brief.attempt)
        try Task.checkCancellation()
        guard try await docket.reserve(brief) else { return nil }
        let answer: CitizenAnswer
        do {
            answer = try await desk.decide(brief)
            try answer.validate(for: brief.motion)
        } catch {
            try Task.checkCancellation()
            if error is CancellationError { throw error }
            // A credential, billing or price failure cannot be fixed by trying
            // the next model. Leave the original decree in force without an order.
            if brief.attempt < Self.maximumAttempts, canSwitchModel(after: error) { return .deferred }
            return try await docket.finish(brief, answer: nil) ? .unresolved : nil
        }
        return try await docket.finish(brief, answer: answer) ? .published : nil
    }
}
