import Foundation

/// Judgment of the question is separate from our ability to answer it.
struct QuestionAssessment: Codable, Equatable, Sendable {
    enum Verdict: String, CaseIterable, Codable, Sendable {
        case admit, decline, clarify
    }

    static let maximumReasonLength = 160

    let verdict: Verdict
    let reason: String
    let tools: [InvestigationAction]

    // A matter admitted without a verified lead starts with an actual inquiry.
    // Remember any failed query so it cannot be bought again or cited as evidence.
    enum EvidenceGap: Codable, Equatable, Sendable {
        case unsearched
        case inconclusive(String)
    }
    var evidenceGap: EvidenceGap? = nil

    func validate() throws {
        guard Self.isPlainText(reason, maximumBytes: 4 * Self.maximumReasonLength),
              reason.unicodeScalars.count <= Self.maximumReasonLength,
              verdict == .admit || tools.isEmpty,
              Set(tools).count == tools.count,
              tools.allSatisfy(Self.catalog.contains) else { throw InvestigationError.invalidPlan }
        guard !tools.isEmpty else { return }
        if tools.contains(.searchWeb) || tools.contains(.tallyCategories) {
            guard tools.count == 1 else { throw InvestigationError.invalidPlan }
        } else {
            // Inspection alone cannot decide a ranking. Comparisons need a
            // baseline and resolve the question without any later inspection.
            guard tools.contains(.countHyphens),
                  !tools.contains(.compareHyphens) || tools.last == .compareHyphens else {
                throw InvestigationError.invalidPlan
            }
        }
    }

    static let catalog: [InvestigationAction] = [.searchWeb, .tallyCategories, .inspectNames, .countHyphens, .compareHyphens]

    static func isPlainText(_ value: String, maximumBytes: Int) -> Bool {
        value.utf8.count <= maximumBytes &&
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        value.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
    }

    var usesWeb: Bool { tools == [.searchWeb] }

    var method: InvestigationMethod? {
        guard !tools.isEmpty, !usesWeb else { return nil }
        return tools.contains(.tallyCategories) ? .frequency : .hyphens
    }

    var requiresReview: Bool { tools.contains(.compareHyphens) }
}

extension Investigation {
    var canStart: Bool { method == .question || !observations.isEmpty }

    func validate(_ assessment: QuestionAssessment, budget: InvestigationBudget) throws {
        try assessment.validate()
        guard !assessment.usesWeb || webEnabled == true else { throw InvestigationError.invalidPlan }
        guard assessment.usesWeb || !observations.isEmpty, !assessment.tools.isEmpty else { return }
        guard assessment.tools.count <= budget.remainingToolCalls else { throw InvestigationError.toolLimitReached }
        // Include intake and a finding. Search also needs a result checkpoint.
        let requiredSteps = 2 + assessment.tools.count + (assessment.usesWeb ? 1 : 0)
        guard requiredSteps <= budget.remainingSteps else { throw InvestigationError.stepLimitReached }
    }
}
