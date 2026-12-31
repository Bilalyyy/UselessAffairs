/// Each committed event carries its own evidence. A verdict refers to the
/// existing rankings and cannot substitute a new winner.
enum InvestigationStep: Codable, Equatable, Sendable {
    case requested(String)
    case received(SearchEvidence?)
    case debated(BlindDebate)
    case cited(WebFinding)
    case assessed(QuestionAssessment, hasObservations: Bool)
    case tallied(Ranking)
    case inspected(variantNames: Int)
    case counted(Ranking)
    case compared(Ranking)
    case concluded
    case withheld
    case inconclusive(String)

    var action: InvestigationAction {
        switch self {
        case .requested: .searchWeb
        case .received: .recordSearch
        case .debated: .prepareDebate
        case .cited: .citeSources
        case .assessed: .assessQuestion
        case .tallied: .tallyCategories
        case .inspected: .inspectNames
        case .counted: .countHyphens
        case .compared: .compareHyphens
        case .concluded: .conclude
        case .withheld, .inconclusive: .withhold
        }
    }
}

struct InvestigationProgress: Codable, Equatable, Sendable {
    let steps: [InvestigationStep]
    // An uncommitted duplicate must not become a search or consume a step.
    // The next accepted checkpoint supersedes this recovery hint.
    private(set) var blockedSearchStep: Int?

    mutating func markBlockedSearch(step: Int) throws {
        guard step == steps.count + 1, case .received = steps.last else {
            throw InvestigationError.invalidCheckpoint
        }
        blockedSearchStep = step
    }
    static let pending = Self(steps: [])

    var actions: [InvestigationAction] { steps.map(\.action) }
    var assessment: QuestionAssessment? {
        guard case .assessed(let result, _) = steps.first else { return nil }
        return result
    }

    var preparedDebate: BlindDebate? {
        for case .debated(let debate) in steps { return debate }
        return nil
    }

    var leavesDebateOpen: Bool {
        guard case .cited(let finding) = steps.last else { return false }
        return finding.position == .open
    }

    var isComplete: Bool {
        switch steps.last {
        case .cited, .concluded, .withheld, .inconclusive: true
        case .assessed(let result, let hasObservations): (!hasObservations && !result.usesWeb) || result.tools.isEmpty
        default: false
        }
    }
    var ranking: Ranking? {
        for step in steps {
            switch step {
            case .counted(let result), .tallied(let result): return result
            default: continue
            }
        }
        return nil
    }
    var comparison: Ranking? {
        for case .compared(let result) in steps { return result }
        return nil
    }
    var variantNames: Int? {
        for case .inspected(let count) in steps { return count }
        return nil
    }
    var leadersChanged: Bool? {
        guard let ranking, let comparison else { return nil }
        return ranking.leaders != comparison.leaders
    }

    enum ValidationMode { case checkpoint, replay }

    func canAdvance(to next: Self, for investigation: Investigation, mode: ValidationMode = .checkpoint) -> Bool {
        guard !isComplete, next.steps.count == steps.count + 1, next.steps.starts(with: steps),
              let step = next.steps.last else { return false }
        if case .assessed(let assessment, let hasObservations) = step {
            guard !assessment.usesWeb || investigation.webEnabled == true,
                  hasObservations == !investigation.observations.isEmpty,
                  (try? assessment.validate()) != nil else { return false }
        }
        guard evidenceIssue(for: step, investigation: investigation) == nil else { return false }
        let allowed = investigation.allowedActions(in: self)
        // Older ballots committed the briefs and ruling together. Only replay
        // accepts that format, after the same evidence checks as the original.
        if case .cited(let finding) = step, finding.arguments != nil {
            return mode == .replay && allowed.contains(.prepareDebate)
        }
        return allowed.contains(step.action)
    }

    init(steps: [InvestigationStep]) {
        self.steps = steps
    }

    // Read the original synthesized Swift enum representation in place.
    // The next checkpoint writes the ordered journal, without replaying a tool.
    init(from decoder: any Decoder) throws {
        enum Legacy: Decodable {
            case pending
            case counted(Ranking)
            case completed(Ranking)
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if container.contains(.steps) {
            steps = try container.decode([InvestigationStep].self, forKey: .steps)
            blockedSearchStep = try container.decodeIfPresent(Int.self, forKey: .blockedSearchStep)
        } else {
            switch try Legacy(from: decoder) {
            case .pending: steps = []
            case .counted(let result): steps = [.counted(result)]
            case .completed(let result): steps = [.counted(result), .concluded]
            }
        }
    }
}
