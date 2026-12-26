struct PlannerDecision: Sendable {
    let action: InvestigationAction
    let usage: ModelUsage

    init(_ action: InvestigationAction, usage: ModelUsage = .zero) {
        self.action = action
        self.usage = usage
    }
}

/// A planner proposes actions. It cannot supply a verdict or execute tools.
protocol InvestigationPlanner: Sendable {
    /// The adapter must bound the provider request to this reservation.
    var maximumUsagePerCall: ModelUsage { get }

    func nextAction(
        for question: String, evidence: HyphenRanking?, budget: InvestigationBudget
    ) async throws -> PlannerDecision
}
