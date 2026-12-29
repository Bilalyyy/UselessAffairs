/// Operator rows stay local. Web research also supplies bounded public excerpts.
struct InvestigationPlan: Sendable {
    let question: String
    let debate: Debate?
    let isDebate: Bool
    let guidance: String
    let allowsAbstention: Bool
    var positions: [Debate.Position] {
        Debate.Position.allCases.filter { $0 != .open || allowsAbstention }
    }
    private(set) var facts: [String: Int]
    let webEnabled: Bool
    let usesWebResearch: Bool
    let sources: [SearchSource]
    let queries: [String]
    private(set) var choices: [InvestigationAction]

    /// A planner that cannot fit the complete search history may only use
    /// decisions that were already available against the committed evidence.
    func finalReview() -> Self? {
        guard usesWebResearch, choices.contains(.searchWeb) else { return nil }
        var review = self
        review.choices.removeAll { $0 == .searchWeb }
        guard !review.choices.isEmpty else { return nil }
        review.facts["remainingSearches"] = 0
        return review
    }

    init(
        _ investigation: Investigation, progress: InvestigationProgress, budget: InvestigationBudget,
        abstentionAvailable: Bool = false
    ) {
        let mission = investigation.mission(for: progress)
        question = investigation.question
        debate = investigation.debate
        isDebate = investigation.isDebate
        webEnabled = investigation.webEnabled == true
        usesWebResearch = progress.assessment?.usesWeb == true
        sources = progress.sources
        queries = progress.priorQueries
        var summary = mission.facts(in: progress)
        summary["observations"] = investigation.observations.count
        let searches = min(budget.searchCredits, budget.remainingToolCalls, max(0, (budget.remainingSteps - 1) / 2))
        if let remaining = summary["remainingSearches"] {
            summary["remainingSearches"] = min(remaining, searches)
        }
        if isDebate { summary["screeningSourceCount"] = progress.screeningSourceCount }
        facts = summary
        let eligible = investigation.allowedActions(in: progress)
        let affordable = mission.preferences(in: progress, budget: budget).filter {
            ($0 != .searchWeb || searches > 0) && eligible.contains($0) && (!$0.usesTool || budget.remainingToolCalls > 0)
        }
        // Never spend the final step on optional work when a verdict is available.
        let verdicts = affordable.filter { !$0.usesTool }
        choices = budget.remainingSteps == 1 && !verdicts.isEmpty ? verdicts : affordable
        allowsAbstention = abstentionAvailable && isDebate && choices == [.citeSources]
            && sources.count > progress.screeningSourceCount
        if choices == [.searchWeb] {
            guidance = "Consider both sides of the question. Seek ordinary facts that could change the ruling."
        } else if allowsAbstention {
            guidance = mission.guidance + """

            Only as a last resort, choose open. Cite a source beyond screeningSourceCount,
            explain the irreconcilable conflict and set an absurdly precise condition for reconsideration.
            """
        } else if webEnabled && progress.steps.isEmpty {
            guidance = mission.guidance + " Use [searchWeb] alone for public research when local data cannot answer."
        } else {
            guidance = mission.guidance
        }
    }
}
