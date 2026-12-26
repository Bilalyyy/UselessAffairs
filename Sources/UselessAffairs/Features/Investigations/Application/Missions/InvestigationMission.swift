enum InvestigationMethod: String, Codable, Sendable {
    case hyphens
    case frequency
}

extension Investigation {
    var mission: any InvestigationMission {
        switch method ?? .hyphens {
        case .hyphens: HyphenMission(review: objection == .excludedTypographicHyphens)
        case .frequency: FrequencyMission()
        }
    }
}

/// Missions own evidence rules and local computations. The runner owns
/// cancellation, budgets and persistence regardless of the question.
protocol InvestigationMission: Sendable {
    var guidance: String { get }
    func facts(in progress: InvestigationProgress) -> [String: Int]
    func eligibleActions(in progress: InvestigationProgress) -> [InvestigationAction]
    func preferences(in progress: InvestigationProgress, budget: InvestigationBudget) -> [InvestigationAction]
    func execute(_ action: InvestigationAction, on observations: [String]) throws -> InvestigationStep
}

extension InvestigationMission {
    func preferences(in progress: InvestigationProgress, budget: InvestigationBudget) -> [InvestigationAction] {
        eligibleActions(in: progress)
    }
}

extension InvestigationAction {
    var description: String {
        switch self {
        case .inspectNames: "Check how many names use typographic hyphens."
        case .countHyphens: "Rank names using ASCII hyphens only."
        case .compareHyphens: "Recount with typographic hyphens and compare leaders."
        case .tallyCategories: "Count observations per category and preserve all ties."
        case .conclude: "Confirm the supported result."
        case .withhold: "Close without an award due to uncertainty."
        }
    }
}
