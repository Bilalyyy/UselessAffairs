/// Operator rows stay local. Web research also supplies bounded public excerpts.
struct InvestigationPlan: Sendable {
    let question: String
    let debate: Debate?
    let guidance: String
    let facts: [String: Int]
    let webEnabled: Bool
    let usesWebResearch: Bool
    let sources: [SearchSource]
    let queries: [String]
    let choices: [InvestigationAction]

    init(_ investigation: Investigation, progress: InvestigationProgress, budget: InvestigationBudget) {
        let mission = investigation.mission(for: progress)
        question = investigation.question
        debate = investigation.debate
        webEnabled = investigation.webEnabled == true
        usesWebResearch = progress.assessment?.usesWeb == true
        sources = progress.sources
        queries = progress.priorQueries
        guidance = webEnabled && progress.steps.isEmpty
            ? mission.guidance + " Use [searchWeb] alone for public research when local data cannot answer."
            : mission.guidance
        var summary = mission.facts(in: progress)
        summary["observations"] = investigation.observations.count
        let searches = min(budget.searchCredits, budget.remainingToolCalls, max(0, (budget.remainingSteps - 1) / 2))
        if let remaining = summary["remainingSearches"] {
            summary["remainingSearches"] = min(remaining, searches)
        }
        if debate != nil { summary["screeningSourceCount"] = progress.screeningSourceCount }
        facts = summary
        let eligible = investigation.allowedActions(in: progress)
        let affordable = mission.preferences(in: progress, budget: budget).filter {
            ($0 != .searchWeb || searches > 0) && eligible.contains($0) && (!$0.usesTool || budget.remainingToolCalls > 0)
        }
        // Never spend the final step on optional work when a verdict is available.
        let verdicts = affordable.filter { !$0.usesTool }
        choices = budget.remainingSteps == 1 && !verdicts.isEmpty ? verdicts : affordable
    }
}
