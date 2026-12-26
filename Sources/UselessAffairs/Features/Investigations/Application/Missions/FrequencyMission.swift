/// Each observation contributes one vote to its exact category.
struct FrequencyMission: InvestigationMission {
    let guidance = "Find the most frequent categories. Keep all ties and limit the finding to the sample."

    func facts(in progress: InvestigationProgress) -> [String: Int] {
        guard let result = progress.ranking else { return [:] }
        return ["maximumFrequency": result.maximum, "leaderCount": result.leaders.count]
    }

    func eligibleActions(in progress: InvestigationProgress) -> [InvestigationAction] {
        if progress.isComplete { return [] }
        return progress.ranking == nil ? [.tallyCategories] : [.conclude]
    }

    func execute(_ action: InvestigationAction, on observations: [String]) throws -> InvestigationStep {
        switch action {
        case .tallyCategories:
            var counts: [String: Int] = [:]
            for category in observations {
                try Task.checkCancellation()
                counts[category, default: 0] += 1
            }
            guard let maximum = counts.values.max() else { throw InvestigationError.noObservations }
            let leaders = counts.compactMap { $0.value == maximum ? $0.key : nil }.sorted()
            return .tallied(Ranking(leaders: leaders, maximum: maximum))
        case .conclude: return .concluded
        default: throw InvestigationError.invalidAction(action)
        }
    }
}
