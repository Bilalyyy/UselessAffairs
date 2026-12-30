import Foundation

/// The day identifies one case even if a later wake uses another model.
struct WinningCase: Sendable {
    let day: Int
    let acceptedBallots: Int
    let seed: Investigation
    let fictionalExhibit: String?
    let initial: InvestigationProgress
    private var researchLimit: Int
    private(set) var finalReviewOnly = false
    private let selectionAttempts: Int

    init(poll: Consultation, edition: TopicEdition, now: TimeInterval) throws {
        guard let report = poll.report(at: now) else { throw ConsultationError.unavailable }
        let winner = report.winner
        guard poll.day == edition.day, edition.shortlist == poll.options.map(\.id),
              let topic = edition.topic(for: winner.id),
              edition.pendingSearch == nil,
              (0...TopicEdition.legacySearchLimit).contains(edition.searchesUsed),
              (1...TopicEdition.modelLimit).contains(edition.attempts) || (edition.attempts == 0 && edition.isStockBallot),
              edition.admissions?[winner.id]?.route == winner.admission,
              let screening = edition.screening(for: winner.id) else {
            throw ConsultationError.invalidSlate
        }
        try topic.validate()
        guard topic.foundingReference == winner.foundingReference,
              topic.question == winner.question, topic.fictionalExhibit == winner.fictionalExhibit else {
            throw ConsultationError.invalidSlate
        }
        fictionalExhibit = winner.fictionalExhibit

        day = poll.day
        acceptedBallots = report.accepted
        researchLimit = edition.remainingInvestigationCredits
        selectionAttempts = edition.attempts
        seed = Investigation(
            id: Investigation.id(forConsultation: day), question: winner.question,
            source: "MUA-\(day)-\(winner.id) — \(report.reason)",
            observations: [], method: .question, webEnabled: true, debate: topic.debate, ballotOnly: topic.ballotOnly
        )
        // Replay only validated journal transitions. Importing an existing
        // receipt must never call the search provider or debit the ledger.
        let assessment: QuestionAssessment
        let imported: [InvestigationStep]
        switch screening {
        case .verified(let evidence):
            // Keep the original assessment text for journals opened before appeals.
            assessment = QuestionAssessment(
                verdict: .admit, reason: "The winning topic passed editorial review with supporting evidence.",
                tools: [.searchWeb]
            )
            imported = [.requested(topic.query), .received(evidence)]
        case .inconclusive, .unsearched:
            let gap: QuestionAssessment.EvidenceGap
            if case .inconclusive = screening { gap = .inconclusive(topic.query) }
            else { gap = .unsearched }
            assessment = QuestionAssessment(
                verdict: .admit, reason: "The winning matter requires independent documentary research.",
                tools: [.searchWeb], evidenceGap: gap
            )
            imported = []
        }
        var progress = InvestigationProgress.pending
        for step in [InvestigationStep.assessed(assessment, hasObservations: false)] + imported {
            let next = InvestigationProgress(steps: progress.steps + [step])
            guard progress.canAdvance(to: next, for: seed) else { throw InvestigationError.invalidCheckpoint }
            progress = next
        }
        initial = progress
    }

    /// A completed search, even an empty one, allows a debate to proceed to decree.
    /// Factual cases still need fresh evidence before duplicate recovery closes research.
    mutating func prepareForResume(at progress: InvestigationProgress, blockedSearch: Bool) {
        guard blockedSearch || seed.shouldCloseResearch(after: progress) else { return }
        guard case .received = progress.steps.last,
              seed.isDebate || progress.sources.count > initial.sources.count else { return }
        let spent = progress.queries.count - initial.queries.count
        guard spent > 0 else { return }
        researchLimit = min(researchLimit, spent)
        finalReviewOnly = true
    }

    func limits(modelAllowance: ModelUsage, perCall: ModelUsage) throws -> InvestigationLimits {
        var remaining = modelAllowance
        // The editorial journal counts attempts, including ambiguous failures.
        // Reserve their full ceiling locally without charging the daily ledger again.
        for _ in 0..<selectionAttempts { remaining = try remaining.subtracting(perCall) }
        let imported = initial.actions.count { $0.usesTool }
        return InvestigationLimits(
            maximumSteps: initial.steps.count + 2 * researchLimit + 1,
            maximumToolCalls: imported + researchLimit,
            maximumModelUsage: remaining
        )
    }
}

protocol WinningCaseQueue: Sendable {
    func hasDueCase() async throws -> Bool
    func prepareNext() async throws -> WinningCase?
    func finish(_ item: WinningCase) async throws
}

struct RunDueInvestigation: Sendable {
    let queue: any WinningCaseQueue
    var diagnostics = InvestigationDiagnostics()
    let makeRunner: @Sendable (WinningCase) throws -> RunInvestigation

    func callAsFunction(oneStep: Bool = false, pacedAt: TimeInterval? = nil) async throws -> InvestigationReport? {
        guard let item = try await diagnostics.observe(.referral, { try await queue.prepareNext() }) else { return nil }
        var trace = diagnostics
        trace.day = item.day
        var runner = try await trace.observe(.setup) { try makeRunner(item) }
        runner.diagnostics = trace
        // A single research decision includes the receipt for any search it requested.
        let firstReading = Sitting.isSession(item.day) && pacedAt.map { $0 < SittingClock(item.day).deliberation } == true
        let report = try await runner(item.seed, oneStep: oneStep || firstReading)
        if report.progress.isComplete {
            try await trace.observe(.publication, step: report.progress.steps.count) {
                try await queue.finish(item)
            }
        }
        return report
    }
}
