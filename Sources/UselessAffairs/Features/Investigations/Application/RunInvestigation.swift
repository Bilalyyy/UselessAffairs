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
    case caseBudgetExceeded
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
    var diagnostics = InvestigationDiagnostics()

    func callAsFunction(_ seed: Investigation, oneStep: Bool = false) async throws -> InvestigationReport {
        try Task.checkCancellation()
        let deadline = ContinuousClock.now.advanced(by: limits.maximumExecutionDuration)
        let session = try await diagnostics.observe(.acquisition) { try await store.acquire(seed) }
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
                try await checkpoint(result.progress, in: session)
                progress = result.progress
                usage = result.usage
                active = result.index
                // The reservation must be durable before a credit can be spent.
                // Finish the result checkpoint even in single-decision mode.
                if case .requested(let query) = progress.steps.last {
                    guard let webSearch else { throw InvestigationError.invalidPlan }
                    let evidence = try await diagnostics.observe(.search, step: progress.steps.count, action: .searchWeb) {
                        try await watchdog.protect {
                            try watchdog.checkDeadline()
                            return try await webSearch.search(query, timeout: ContinuousClock.now.duration(to: deadline))
                        }
                    }
                    try watchdog.checkDeadline()
                    progress = InvestigationProgress(steps: progress.steps + [.received(evidence)])
                    try await checkpoint(progress, in: session)
                }
                if oneStep { break }
            }
        } catch {
            // Preserve the original failure. A lease also expires if cleanup fails.
            try? await diagnostics.observe(.release) { try await store.release(session) }
            throw error
        }
        if !progress.isComplete {
            try await diagnostics.observe(.release) { try await store.release(session) }
        }
        return InvestigationReport(
            investigation: session.investigation, progress: progress, previousStepCount: session.progress.actions.count
        )
    }

    private func checkpoint(_ progress: InvestigationProgress, in session: InvestigationSession) async throws {
        try await diagnostics.observe(.checkpoint, step: progress.steps.count, action: progress.steps.last?.action) {
            try await store.save(progress, in: session)
        }
    }

    private func advance(
        from progress: InvestigationProgress, spent: ModelUsage, watchdog: InvestigationWatchdog,
        index: Int, finalReviewOnly forcedReview: Bool = false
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
        let nextStep = progress.steps.count + 1
        let reserved = try await diagnostics.observe(.reservation, step: nextStep) {
            do {
                return try spent.reserving(allowance, within: limits.maximumModelUsage)
            } catch InvestigationError.modelBudgetExceeded {
                // A larger fallback may be unaffordable while the primary still fits on resume.
                if index > 0, (try? spent.reserving(planner.maximumUsagePerCall, within: limits.maximumModelUsage)) != nil {
                    throw InvestigationError.modelBudgetExceeded
                }
                throw InvestigationError.caseBudgetExceeded
            }
        }
        // Failed attempts can leave less capacity than the step count suggests.
        // Keep one full model call for evaluating any newly purchased evidence.
        let canReview = (try? reserved.reserving(allowance, within: limits.maximumModelUsage)) != nil
        // Decide from committed receipts before even asking Tavily for quota.
        let converged = session.investigation.shouldCloseResearch(after: progress)
        let finalReviewOnly = forcedReview || converged
        var searchCredits = 0
        if !finalReviewOnly, canReview, progress.assessment?.usesWeb == true, eligible.contains(.searchWeb),
           remainingTools > 0, limits.maximumSteps - progress.actions.count >= 3 {
            searchCredits = try await diagnostics.observe(.quota, step: nextStep) {
                guard let webSearch else { throw InvestigationError.invalidPlan }
                let quota = try await webSearch.quota(timeout: ContinuousClock.now.duration(to: watchdog.deadline))
                try watchdog.checkDeadline()
                let available = try await store.reconcile(quota, in: session)
                if available == 0 && progress.sources.isEmpty && !session.investigation.isDebate {
                    throw InvestigationError.searchBudgetExceeded
                }
                return available
            }
        }

        // Abstention needs fresh evidence and closed research. A repetitive
        // line of inquiry alone must lead to a ruling.
        var abstentionAvailable = false
        if !converged, searchCredits == 0, session.investigation.isDebate,
           progress.sources.count > progress.screeningSourceCount {
            abstentionAvailable = try await store.mayAbstain(in: session)
        }

        // Reserve the worst case before a request. If the process dies or usage
        // is unknown the reservation remains charged across subsequent wakes.
        if reserved != spent {
            try await diagnostics.observe(.reservation, step: nextStep) {
                try await store.updateUsage(from: spent, to: reserved, in: session)
            }
        }

        try watchdog.checkDeadline()
        let budget = InvestigationBudget(
            limits: limits,
            remainingExecutionDuration: ContinuousClock.now.duration(to: watchdog.deadline),
            remainingSteps: finalReviewOnly ? 1 : limits.maximumSteps - progress.actions.count,
            remainingToolCalls: finalReviewOnly ? 0 : remainingTools,
            remainingModelUsage: try limits.maximumModelUsage.subtracting(spent),
            searchCredits: searchCredits
        )
        guard budget.remainingExecutionDuration > .zero else { throw InvestigationError.executionTimedOut }
        let plan = InvestigationPlan(session.investigation, progress: progress, budget: budget,
                                     abstentionAvailable: abstentionAvailable)
        let canIssueDecree = plan.isDebate && plan.choices.contains(.citeSources)
        let unused: ModelUsage
        let step: InvestigationStep
        let finalReview = plan.usesWebResearch && !plan.choices.contains(.searchWeb)
        var incident = InvestigationDiagnostics.Incident(
            stage: finalReview ? .determination : .planning, day: diagnostics.day, step: nextStep, planner: index
        )
        do {
            let decision = try await watchdog.plan(with: current, plan: plan, budget: budget)
            incident.stage = .validation
            incident.action = decision.action
            unused = try allowance.subtracting(decision.usage)
            step = try validate(decision, for: session, progress: progress, plan: plan, budget: budget)
            if let issue = progress.evidenceIssue(for: step, investigation: session.investigation) {
                incident.evidenceIssue = issue
                throw InvestigationError.invalidPlan
            }
            if case .requested(let query) = step, canIssueDecree, progress.repeatsResearch(query) {
                incident.evidenceIssue = .repeatedQuery
                throw InvestigationError.invalidPlan
            }
        } catch {
            incident.switchingModel = index < fallbackPlanners.count && canSwitchModel(after: error)
            await diagnostics.record(incident, error)
            // A fallback may fail on a different rule. Persist the search block
            // before handing over, and give the next reader only a decision.
            let duplicate = incident.evidenceIssue == .repeatedQuery
            if duplicate, case .received = progress.steps.last, canIssueDecree || !incident.switchingModel {
                try await diagnostics.observe(.checkpoint, step: nextStep) {
                    try await store.markBlockedSearch(step: nextStep, in: session)
                }
            }
            guard incident.switchingModel else { throw error }
            // Keep the failed reservation charged. Recompute affordability before
            // trying the next model, without executing or committing a failed tool.
            try watchdog.checkDeadline()
            return try await advance(
                from: progress, spent: reserved, watchdog: watchdog, index: index + 1,
                finalReviewOnly: finalReviewOnly || (duplicate && canIssueDecree)
            )
        }
        let charged = try reserved.subtracting(unused)
        if charged != reserved {
            try await diagnostics.observe(.settlement, step: nextStep, action: step.action) {
                try await store.updateUsage(from: reserved, to: charged, in: session)
            }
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
            guard let finding = decision.finding, finding.position != .open || plan.allowsAbstention else {
                throw InvestigationError.invalidPlan
            }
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
        return step
    }
}
