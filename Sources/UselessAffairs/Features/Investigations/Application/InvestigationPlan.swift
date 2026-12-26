/// A planner receives only aggregate facts. Source rows stay local.
struct InvestigationPlan: Sendable {
    let question: String
    let guidance: String
    let facts: [String: Int]
    let choices: [InvestigationAction]

    init(_ investigation: Investigation, progress: InvestigationProgress, budget: InvestigationBudget) {
        let mission = investigation.mission(for: progress)
        question = investigation.question
        guidance = mission.guidance
        var summary = mission.facts(in: progress)
        summary["observations"] = investigation.observations.count
        facts = summary
        let eligible = investigation.allowedActions(in: progress)
        let affordable = mission.preferences(in: progress, budget: budget).filter {
            eligible.contains($0) && (!$0.usesTool || budget.remainingToolCalls > 0)
        }
        // Never spend the final step on optional work when a verdict is available.
        let verdicts = affordable.filter { !$0.usesTool }
        choices = budget.remainingSteps == 1 && !verdicts.isEmpty ? verdicts : affordable
    }
}
