/// Deterministic stand-in for a tool-calling model during offline runs.
struct OfflineInvestigationPlanner: InvestigationPlanner {
    let maximumUsagePerCall = ModelUsage.zero

    func nextAction(
        for plan: InvestigationPlan, budget: InvestigationBudget
    ) async throws -> PlannerDecision {
        guard let first = plan.choices.first else { throw InvestigationError.toolLimitReached }
        return PlannerDecision(first)
    }
}
