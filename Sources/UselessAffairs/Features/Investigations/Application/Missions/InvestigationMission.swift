enum InvestigationMethod: String, Codable, Sendable {
    case question
    case hyphens
    case frequency
}

extension Investigation {
    /// Earlier ballots already carry briefs. New ones acquire them during the investigation.
    func webMission(after progress: InvestigationProgress) -> WebResearchMission {
        guard isDebate else { return .factual }
        return debate == nil && progress.preparedDebate == nil ? .briefing : .deliberation
    }

    func mission(for progress: InvestigationProgress) -> any InvestigationMission {
        guard method == .question, let assessment = progress.assessment else { return mission }
        if assessment.usesWeb { return webMission(after: progress) }
        switch assessment.method {
        case .frequency: return FrequencyMission()
        case .hyphens: return HyphenMission(review: assessment.requiresReview)
        default: return QuestionMission()
        }
    }

    func allowedActions(in progress: InvestigationProgress) -> [InvestigationAction] {
        let eligible = mission(for: progress).eligibleActions(in: progress)
        // Only older journals may close a debate without a formal decree.
        if ballotOnly == true, progress.assessment?.usesWeb == true { return eligible.filter { $0 != .withhold } }
        guard let assessment = progress.assessment, !assessment.usesWeb else { return eligible }
        let remaining = assessment.tools.filter { !progress.actions.contains($0) }
        if let next = remaining.first(where: eligible.contains) { return [next] }
        return eligible.filter { !$0.usesTool }
    }

    var mission: any InvestigationMission {
        switch method ?? .hyphens {
        case .question: QuestionMission()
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
    func description(for plan: InvestigationPlan) -> String {
        switch self {
        case .prepareDebate: "Submit two opposing briefs for independent consideration."
        case .citeSources where plan.isDebate:
            "Issue the decree implementing the selected position."
        case .searchWeb: "Seek public background with a new query. No URLs or private data."
        case .citeSources: "State a decision with reasons and supporting source IDs."
        case .recordSearch: "Record the gateway response."
        case .assessQuestion: "Assess the question and propose an ordered plan."
        case .inspectNames: "Check how many names use typographic hyphens."
        case .countHyphens: "Rank names using ASCII hyphens only."
        case .compareHyphens: "Recount with typographic hyphens and compare leaders."
        case .tallyCategories: "Count observations per category and preserve all ties."
        case .conclude: "Confirm the supported result."
        case .withhold: "Close without an award due to uncertainty."
        }
    }
}
