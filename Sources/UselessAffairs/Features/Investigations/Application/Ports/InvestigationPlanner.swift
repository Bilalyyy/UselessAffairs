struct PlannerDecision: Sendable {
    let action: InvestigationAction
    let usage: ModelUsage
    let assessment: QuestionAssessment?
    private(set) var query: String?
    private(set) var arguments: Debate?
    private(set) var finding: WebFinding?

    private(set) var withholdingReason: String?

    init(withholdingReason: String, usage: ModelUsage) {
        self.init(.withhold, usage: usage)
        self.withholdingReason = withholdingReason
    }

    init(query: String, usage: ModelUsage) {
        self.init(.searchWeb, usage: usage)
        self.query = query
    }

    init(arguments: Debate, usage: ModelUsage) {
        self.init(.prepareDebate, usage: usage)
        self.arguments = arguments
    }

    init(finding: WebFinding, usage: ModelUsage) {
        self.init(.citeSources, usage: usage)
        self.finding = finding
    }

    init(_ action: InvestigationAction, usage: ModelUsage = .zero) {
        self.assessment = nil
        self.action = action
        self.usage = usage
    }

    init(assessment: QuestionAssessment, usage: ModelUsage = .zero) {
        self.action = .assessQuestion
        self.assessment = assessment
        self.usage = usage
    }
}

/// A planner assesses questions and proposes actions. Application validates plans and executes tools.
protocol InvestigationPlanner: Sendable {
    /// The adapter must bound the provider request to this reservation.
    var maximumUsagePerCall: ModelUsage { get }

    func nextAction(
        for plan: InvestigationPlan, budget: InvestigationBudget
    ) async throws -> PlannerDecision
}
