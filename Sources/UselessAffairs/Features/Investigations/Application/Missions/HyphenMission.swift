struct HyphenMission: InvestigationMission {
    let review: Bool

    var guidance: String {
        review
            ? "Check whether including U+2010 and U+2011 changes the leaders. Withhold if unresolved."
            : "Rank by ASCII hyphen count. Review alternative spellings only if necessary."
    }

    func facts(in progress: InvestigationProgress) -> [String: Int] {
        var facts: [String: Int] = [:]
        facts["namesWithVariants"] = progress.variantNames
        facts["asciiMaximum"] = progress.ranking?.maximum
        facts["leaderCount"] = progress.ranking?.leaders.count
        facts["alternativeMaximum"] = progress.comparison?.maximum
        facts["leadersChanged"] = progress.leadersChanged.map { $0 ? 1 : 0 }
        return facts
    }

    func eligibleActions(in progress: InvestigationProgress) -> [InvestigationAction] {
        if progress.isComplete { return [] }
        if let changed = progress.leadersChanged { return changed ? [.withhold] : [.conclude] }
        var choices: [InvestigationAction] = []
        if progress.variantNames == nil { choices.append(.inspectNames) }
        if progress.ranking == nil {
            choices.append(.countHyphens)
        } else {
            if progress.variantNames != 0 { choices.append(.compareHyphens) }
            if !review || progress.variantNames == 0 { choices.append(.conclude) }
            if review, let count = progress.variantNames, count > 0 { choices.append(.withhold) }
        }
        return choices
    }

    func preferences(in progress: InvestigationProgress, budget: InvestigationBudget) -> [InvestigationAction] {
        // Leave enough capacity for a baseline and a verdict after inspection.
        var choices = eligibleActions(in: progress)
        if progress.ranking == nil && (budget.remainingSteps < 3 || budget.remainingToolCalls < 2) {
            choices.removeAll { $0 == .inspectNames }
        }
        let inspectFirst = review && budget.remainingSteps >= 4 && budget.remainingToolCalls >= 3
        let order: [InvestigationAction] = inspectFirst
            ? [.inspectNames, .countHyphens, .compareHyphens, .conclude, .withhold]
            : [.conclude, .countHyphens, .compareHyphens, .withhold, .inspectNames]
        return order.filter(choices.contains)
    }

    func execute(_ action: InvestigationAction, on observations: [String]) throws -> InvestigationStep {
        let tool = CountHyphens()
        switch action {
        case .inspectNames: return .inspected(variantNames: try tool.variantNameCount(in: observations))
        case .countHyphens: return .counted(try tool(observations))
        case .compareHyphens: return .compared(try tool(observations, includingVariants: true))
        case .conclude: return .concluded
        case .withhold: return .withheld
        default: throw InvestigationError.invalidAction(action)
        }
    }
}
