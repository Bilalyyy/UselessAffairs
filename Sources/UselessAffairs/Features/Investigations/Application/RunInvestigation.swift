enum InvestigationError: Error, Equatable {
    case noObservations
    case invalidAction(InvestigationAction)
    case stepLimitReached
    case toolLimitReached
    case modelBudgetExceeded
    case executionTimedOut
    case plannerTimedOut
    case alreadyRunning
    case leaseLost
    case invalidCheckpoint
}

struct RunInvestigation: Sendable {
    let planner: any InvestigationPlanner
    let store: any InvestigationStore
    let limits: InvestigationLimits

    func callAsFunction(_ seed: Investigation, oneStep: Bool = false) async throws -> InvestigationReport {
        try Task.checkCancellation()
        let deadline = ContinuousClock.now.advanced(by: limits.maximumExecutionDuration)
        let session = try await store.acquire(seed)
        let watchdog = InvestigationWatchdog(store: store, session: session, deadline: deadline)
        var progress = session.progress
        var usage = session.modelUsage

        do {
            while !progress.isComplete {
                let previous = progress
                let spent = usage
                let result = try await watchdog.protect {
                    try await advance(from: previous, spent: spent, watchdog: watchdog)
                }
                try watchdog.checkDeadline()
                try await store.save(result.progress, in: session)
                progress = result.progress
                usage = result.usage
                if oneStep { break }
            }
        } catch {
            // Preserve the original failure. A lease also expires if cleanup fails.
            try? await store.release(session)
            throw error
        }
        if !progress.isComplete { try await store.release(session) }
        return InvestigationReport(
            investigation: session.investigation, progress: progress, previousStepCount: session.progress.actions.count
        )
    }

    private func advance(
        from progress: InvestigationProgress, spent: ModelUsage, watchdog: InvestigationWatchdog
    ) async throws -> (progress: InvestigationProgress, usage: ModelUsage) {
        let session = watchdog.session
        guard !session.investigation.names.isEmpty else { throw InvestigationError.noObservations }
        guard progress.actions.count < limits.maximumSteps else { throw InvestigationError.stepLimitReached }
        let calls = progress.actions.count { $0 == .countHyphens }
        if progress == .pending && calls >= limits.maximumToolCalls { throw InvestigationError.toolLimitReached }
        guard limits.maximumPlannerDuration > .zero else { throw InvestigationError.plannerTimedOut }

        // Reserve the worst case before a request. If the process dies or usage
        // is unknown the reservation remains charged across subsequent wakes.
        let allowance = planner.maximumUsagePerCall
        let reserved = try spent.reserving(allowance, within: limits.maximumModelUsage)
        if reserved != spent {
            try await store.updateUsage(from: spent, to: reserved, in: session)
        }

        try watchdog.checkDeadline()
        let budget = InvestigationBudget(
            limits: limits,
            remainingExecutionDuration: ContinuousClock.now.duration(to: watchdog.deadline),
            remainingSteps: limits.maximumSteps - progress.actions.count,
            remainingToolCalls: max(0, limits.maximumToolCalls - calls),
            remainingModelUsage: try limits.maximumModelUsage.subtracting(spent)
        )
        guard budget.remainingExecutionDuration > .zero else { throw InvestigationError.executionTimedOut }
        let decision = try await watchdog.plan(with: planner, evidence: progress.ranking, budget: budget)
        let unused = try allowance.subtracting(decision.usage)
        let charged = try reserved.subtracting(unused)
        if charged != reserved {
            try await store.updateUsage(from: reserved, to: charged, in: session)
        }
        try watchdog.checkDeadline()
        switch (decision.action, progress) {
        case (.countHyphens, .pending):
            return (.counted(try CountHyphens()(session.investigation.names)), charged)
        case (.conclude, .counted(let ranking)):
            return (.completed(ranking), charged)
        default:
            throw InvestigationError.invalidAction(decision.action)
        }
    }
}
