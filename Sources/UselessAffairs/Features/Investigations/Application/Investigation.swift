struct Investigation: Codable, Sendable {
    let id: String
    let question: String
    let source: String
    let names: [String]
}

struct HyphenRanking: Codable, Equatable, Sendable {
    let leaders: [String]
    let maximum: Int
}

enum InvestigationAction: String, Sendable {
    case countHyphens
    case conclude
}

// Each state contains exactly the evidence needed to resume the next step.
// The action history is unambiguous for this linear, two-step workflow.
enum InvestigationProgress: Codable, Equatable, Sendable {
    case pending
    case counted(HyphenRanking)
    case completed(HyphenRanking)

    var ranking: HyphenRanking? {
        switch self {
        case .pending: nil
        case .counted(let ranking), .completed(let ranking): ranking
        }
    }

    var actions: [InvestigationAction] {
        switch self {
        case .pending: []
        case .counted: [.countHyphens]
        case .completed: [.countHyphens, .conclude]
        }
    }

    /// A conclusion must preserve the evidence committed by the counting step.
    func canAdvance(to next: Self) -> Bool {
        switch (self, next) {
        case (.pending, .counted): true
        case (.counted(let evidence), .completed(let verdict)): evidence == verdict
        default: false
        }
    }

    var isComplete: Bool {
        if case .completed = self { return true }
        return false
    }
}

struct InvestigationReport: Sendable {
    let investigation: Investigation
    let progress: InvestigationProgress
    let previousStepCount: Int
}
