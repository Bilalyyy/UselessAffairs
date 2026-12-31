import Foundation

/// Only this projection crosses the boundary from the private case to the register.
struct Decree: Codable, Equatable, Sendable {
    enum Outcome: String, Codable, Sendable { case ruling, withheld }

    let day: Int
    let issuedAt: Date
    let outcome: Outcome
    let decision: String
    let reason: String
    let reply: String?
    let sources: [String]
    let debate: Debate?
    let position: Debate.Position?
    let fictionalExhibit: String?

    init(case item: WinningCase, progress: InvestigationProgress, issuedAt: Date) throws {
        guard progress.steps.starts(with: item.initial.steps) else { throw InvestigationError.invalidCheckpoint }

        // Check each transition again before making stored evidence public.
        var journal = item.initial
        for step in progress.steps.dropFirst(journal.steps.count) {
            let next = InvestigationProgress(steps: journal.steps + [step])
            guard journal.canAdvance(to: next, for: item.seed, mode: .replay) else {
                throw InvestigationError.invalidCheckpoint
            }
            journal = next
        }

        day = item.day
        fictionalExhibit = item.fictionalExhibit
        self.issuedAt = issuedAt
        let evidence = journal.sources
        switch journal.steps.last {
        case .cited(let finding):
            guard let reason = finding.reason else { throw InvestigationError.invalidCheckpoint }
            debate = item.seed.debate ?? journal.preparedDebate?.arguments ?? finding.arguments
            outcome = .ruling
            position = finding.position
            decision = finding.summary
            self.reason = reason
            reply = finding.reply
            // The journal validated one-based IDs against this exact deduplicated list.
            sources = finding.citations.map { evidence[$0 - 1].url }
        case .inconclusive(let reason):
            debate = item.seed.debate
            outcome = .withheld
            position = nil
            decision = "The Ministry withholds a determination."
            self.reason = reason
            reply = nil
            sources = evidence.map(\.url)
        default:
            throw InvestigationError.invalidCheckpoint
        }
    }
}
