enum InvestigationError: Error, Equatable {
    case invalidQuota
    case searchBudgetExceeded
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
    var webSearch: (any WebSearch)? = nil

    var fallbackPlanners: [any InvestigationPlanner] = []

    func callAsFunction(_ seed: Investigation, oneStep: Bool = false) async throws -> InvestigationReport {
        try Task.checkCancellation()
        let deadline = ContinuousClock.now.advanced(by: limits.maximumExecutionDuration)
        let session = try await store.acquire(seed)
        let watchdog = InvestigationWatchdog(store: store, session: session, deadline: deadline)
        var progress = session.progress
        var usage = session.modelUsage
        var active = 0

        do {
            while !progress.isComplete {
                let previous = progress
                let spent = usage
                let start = active
                let result = try await watchdog.protect {
                    try await advance(from: previous, spent: spent, watchdog: watchdog, index: start)
                }
                try watchdog.checkDeadline()
                try await store.save(result.progress, in: session)
                progress = result.progress
                usage = result.usage
                active = result.index
                // The reservation must be durable before a credit can be spent.
                // Finish the result checkpoint even in single-decision mode.
                if case .requested(let query) = progress.steps.last {
                    guard let webSearch else { throw InvestigationError.invalidPlan }
                    let evidence = try await watchdog.protect {
                        try watchdog.checkDeadline()
                        return try await webSearch.search(query, timeout: ContinuousClock.now.duration(to: deadline))
                    }
                    try watchdog.checkDeadline()
                    progress = InvestigationProgress(steps: progress.steps + [.received(evidence)])
                    try await store.save(progress, in: session)
                }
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
        from progress: InvestigationProgress, spent: ModelUsage, watchdog: InvestigationWatchdog, index: Int
    ) async throws -> (progress: InvestigationProgress, usage: ModelUsage, index: Int) {
        let session = watchdog.session
        guard session.investigation.canStart else { throw InvestigationError.noObservations }
        guard progress.actions.count < limits.maximumSteps else { throw InvestigationError.stepLimitReached }
        // A recovered reservation may already have reached the provider.
        // Record the unknown outcome without replaying the request.
        if case .requested = progress.steps.last {
            return (InvestigationProgress(steps: progress.steps + [.received(nil)]), spent, index)
        }
        let calls = progress.actions.count { $0.usesTool }
        let remainingTools = max(0, limits.maximumToolCalls - calls)
        let eligible = session.investigation.allowedActions(in: progress)
        guard remainingTools > 0 || eligible.contains(where: { !$0.usesTool }) else {
            throw InvestigationError.toolLimitReached
        }
        guard limits.maximumPlannerDuration > .zero else { throw InvestigationError.plannerTimedOut }

        let current = index == 0 ? planner : fallbackPlanners[index - 1]
        let allowance = current.maximumUsagePerCall
        let reserved = try spent.reserving(allowance, within: limits.maximumModelUsage)
        // Failed attempts can leave less capacity than the step count suggests.
        // Keep one full model call for evaluating any newly purchased evidence.
        let canReview = (try? reserved.reserving(allowance, within: limits.maximumModelUsage)) != nil
        var searchCredits = 0
        if canReview, progress.assessment?.usesWeb == true, eligible.contains(.searchWeb),
           remainingTools > 0, limits.maximumSteps - progress.actions.count >= 3 {
            guard let webSearch else { throw InvestigationError.invalidPlan }
            let quota = try await webSearch.quota(timeout: ContinuousClock.now.duration(to: watchdog.deadline))
            try watchdog.checkDeadline()
            searchCredits = try await store.reconcile(quota, in: session)
            if searchCredits == 0 && progress.sources.isEmpty { throw InvestigationError.searchBudgetExceeded }
        }

        // Reserve the worst case before a request. If the process dies or usage
        // is unknown the reservation remains charged across subsequent wakes.
        if reserved != spent {
            try await store.updateUsage(from: spent, to: reserved, in: session)
        }

        try watchdog.checkDeadline()
        let budget = InvestigationBudget(
            limits: limits,
            remainingExecutionDuration: ContinuousClock.now.duration(to: watchdog.deadline),
            remainingSteps: limits.maximumSteps - progress.actions.count,
            remainingToolCalls: remainingTools,
            remainingModelUsage: try limits.maximumModelUsage.subtracting(spent),
            searchCredits: searchCredits
        )
        guard budget.remainingExecutionDuration > .zero else { throw InvestigationError.executionTimedOut }
        let plan = InvestigationPlan(session.investigation, progress: progress, budget: budget)
        let unused: ModelUsage
        let step: InvestigationStep
        do {
            let decision = try await watchdog.plan(with: current, plan: plan, budget: budget)
            unused = try allowance.subtracting(decision.usage)
            step = try validate(decision, for: session, progress: progress, plan: plan, budget: budget)
        } catch where index < fallbackPlanners.count && canSwitchModel(after: error) {
            // Keep the failed reservation charged. Recompute affordability before
            // trying the next model, without executing or committing a failed tool.
            try watchdog.checkDeadline()
            return try await advance(from: progress, spent: reserved, watchdog: watchdog, index: index + 1)
        }
        let charged = try reserved.subtracting(unused)
        if charged != reserved {
            try await store.updateUsage(from: reserved, to: charged, in: session)
        }
        try watchdog.checkDeadline()
        return (InvestigationProgress(steps: progress.steps + [step]), charged, index)
    }

    private func validate(
        _ decision: PlannerDecision, for session: InvestigationSession,
        progress: InvestigationProgress, plan: InvestigationPlan, budget: InvestigationBudget
    ) throws -> InvestigationStep {
        guard plan.choices.contains(decision.action) else {
            throw InvestigationError.invalidAction(decision.action)
        }

        let step: InvestigationStep
        if decision.action == .searchWeb {
            guard let query = decision.query, webSearch != nil else { throw InvestigationError.invalidPlan }
            step = .requested(query)
        } else if decision.action == .citeSources {
            guard let finding = decision.finding else { throw InvestigationError.invalidPlan }
            step = .cited(finding)
        } else if decision.action == .withhold, progress.assessment?.usesWeb == true {
            guard let reason = decision.withholdingReason else { throw InvestigationError.invalidPlan }
            step = .inconclusive(reason)
        } else if decision.action == .assessQuestion {
            guard let assessment = decision.assessment else { throw InvestigationError.invalidPlan }
            try session.investigation.validate(assessment, budget: budget)
            step = .assessed(assessment, hasObservations: !session.investigation.observations.isEmpty)
        } else {
            let mission = session.investigation.mission(for: progress)
            step = try mission.execute(decision.action, on: session.investigation.observations)
        }
        guard progress.acceptsWebEvidence(step, requiresInquiry: session.investigation.debate != nil) else {
            throw InvestigationError.invalidPlan
        }
        return step
    }
}
