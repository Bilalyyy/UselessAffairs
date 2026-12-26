/// A planner proposes actions. It cannot supply a verdict or execute tools.
protocol InvestigationPlanner: Sendable {
    func nextAction(for question: String, evidence: HyphenRanking?) async throws -> InvestigationAction
}
