enum InvestigationError: Error, Equatable {
    case noObservations
    case invalidAction(InvestigationAction)
    case stepLimitReached
}

struct RunInvestigation: Sendable {
    let planner: any InvestigationPlanner
    let stepLimit: Int

    func callAsFunction(_ investigation: Investigation) async throws -> InvestigationReport {
        // Reject an empty dataset before spending a planner call.
        guard !investigation.names.isEmpty else { throw InvestigationError.noObservations }

        var evidence: HyphenRanking?
        var actions: [InvestigationAction] = []

        while actions.count < stepLimit {
            try Task.checkCancellation()
            let action = try await planner.nextAction(for: investigation.question, evidence: evidence)
            try Task.checkCancellation()

            // Reject stale or premature proposals before invoking a tool.
            switch (action, evidence) {
            case (.countHyphens, nil):
                evidence = try CountHyphens()(investigation.names)
                actions.append(action)
            case (.conclude, let ranking?):
                return InvestigationReport(
                    ranking: ranking,
                    actions: actions + [action]
                )
            default:
                throw InvestigationError.invalidAction(action)
            }
        }
        throw InvestigationError.stepLimitReached
    }
}
