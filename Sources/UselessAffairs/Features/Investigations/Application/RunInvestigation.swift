enum InvestigationError: Error, Equatable {
    case invalidPlan
    case invalidQuestion
    case invalidObservations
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
        guard session.investigation.canStart else { throw InvestigationError.noObservations }
        guard progress.actions.count < limits.maximumSteps else { throw InvestigationError.stepLimitReached }
        let calls = progress.actions.count { $0.usesTool }
        let remainingTools = max(0, limits.maximumToolCalls - calls)
        let eligible = session.investigation.allowedActions(in: progress)
        guard remainingTools > 0 || eligible.contains(where: { !$0.usesTool }) else {
            throw InvestigationError.toolLimitReached
        }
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
            remainingToolCalls: remainingTools,
            remainingModelUsage: try limits.maximumModelUsage.subtracting(spent)
        )
        guard budget.remainingExecutionDuration > .zero else { throw InvestigationError.executionTimedOut }
        let plan = InvestigationPlan(session.investigation, progress: progress, budget: budget)
        let decision = try await watchdog.plan(with: planner, plan: plan, budget: budget)
        let unused = try allowance.subtracting(decision.usage)
        let charged = try reserved.subtracting(unused)
        if charged != reserved {
            try await store.updateUsage(from: reserved, to: charged, in: session)
        }
        try watchdog.checkDeadline()
        guard plan.choices.contains(decision.action) else {
            throw InvestigationError.invalidAction(decision.action)
        }

        let step: InvestigationStep
        if decision.action == .assessQuestion {
            guard let assessment = decision.assessment else { throw InvestigationError.invalidPlan }
            try session.investigation.validate(assessment, budget: budget)
            step = .assessed(assessment, hasObservations: !session.investigation.observations.isEmpty)
        } else {
            let mission = session.investigation.mission(for: progress)
            step = try mission.execute(decision.action, on: session.investigation.observations)
        }
        return (InvestigationProgress(steps: progress.steps + [step]), charged)
    }
}
