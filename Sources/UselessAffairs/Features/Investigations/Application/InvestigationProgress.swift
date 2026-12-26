/// Each committed event carries its own evidence. A verdict refers to the
/// existing rankings and cannot substitute a new winner.
enum InvestigationStep: Codable, Equatable, Sendable {
    case tallied(Ranking)
    case inspected(variantNames: Int)
    case counted(Ranking)
    case compared(Ranking)
    case concluded
    case withheld

    var action: InvestigationAction {
        switch self {
        case .tallied: .tallyCategories
        case .inspected: .inspectNames
        case .counted: .countHyphens
        case .compared: .compareHyphens
        case .concluded: .conclude
        case .withheld: .withhold
        }
    }
}

struct InvestigationProgress: Codable, Equatable, Sendable {
    let steps: [InvestigationStep]
    static let pending = Self(steps: [])

    var actions: [InvestigationAction] { steps.map(\.action) }
    var isComplete: Bool { steps.last?.action.usesTool == false }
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

    func canAdvance(to next: Self, for investigation: Investigation) -> Bool {
        guard next.steps.count == steps.count + 1, next.steps.starts(with: steps),
              let action = next.actions.last else { return false }
        return investigation.mission.eligibleActions(in: self).contains(action)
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
        } else {
            switch try Legacy(from: decoder) {
            case .pending: steps = []
            case .counted(let result): steps = [.counted(result)]
            case .completed(let result): steps = [.counted(result), .concluded]
            }
        }
    }
}
