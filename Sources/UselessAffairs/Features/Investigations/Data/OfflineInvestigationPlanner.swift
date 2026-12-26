/// Deterministic stand-in for a tool-calling model during offline runs.
struct OfflineInvestigationPlanner: InvestigationPlanner {
    let maximumUsagePerCall = ModelUsage.zero

    func nextAction(
        for question: String, evidence: HyphenRanking?, budget: InvestigationBudget
    ) async throws -> PlannerDecision {
        PlannerDecision(evidence == nil ? .countHyphens : .conclude)
    }
}

extension Investigation {
    static let sample = Investigation(
        id: "municipal-hyphens-sample-v1",
        question: "Which sample municipality names contain the most hyphens?",
        source: "Synthetic municipality names, sample 1",
        names: ["Northmere", "West-on-Alder", "East-Fen", "Upper-Ash-Vale"]
    )
}
