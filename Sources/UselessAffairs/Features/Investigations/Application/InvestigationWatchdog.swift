/// Both timers use a monotonic clock. Persisted leases use wall time so that
/// a different process can take over after a crash.
struct InvestigationWatchdog: Sendable {
    let store: any InvestigationStore
    let session: InvestigationSession
    let deadline: ContinuousClock.Instant

    func checkDeadline() throws {
        try Task.checkCancellation()
        guard ContinuousClock.now < deadline else { throw InvestigationError.executionTimedOut }
    }

    /// Join the heartbeat before committing a terminal state. A renewal racing
    /// with completion would otherwise interpret a released lease as lost.
    func protect<T: Sendable>(_ operation: @escaping @Sendable () async throws -> T) async throws -> T {
        try checkDeadline()
        return try await withThrowingTaskGroup(of: T.self) { group in
            defer { group.cancelAll() }
            group.addTask {
                while true {
                    try await Task.sleep(for: store.heartbeatInterval)
                    try checkDeadline()
                    try await store.renew(session)
                }
            }
            group.addTask {
                try await Task.sleep(until: deadline, clock: .continuous)
                throw InvestigationError.executionTimedOut
            }
            group.addTask(operation: operation)
            guard let result = try await group.next() else { throw CancellationError() }
            return result
        }
    }

    func plan(
        with planner: any InvestigationPlanner, evidence: HyphenRanking?, budget: InvestigationBudget
    ) async throws -> PlannerDecision {
        let callDeadline = ContinuousClock.now.advanced(by: budget.limits.maximumPlannerDuration)
        let request: @Sendable () async throws -> PlannerDecision = {
            // A queued task may start after its deadline.
            try checkDeadline()
            guard ContinuousClock.now < callDeadline else { throw InvestigationError.plannerTimedOut }
            let decision = try await planner.nextAction(
                for: session.investigation.question, evidence: evidence, budget: budget
            )
            try checkDeadline()
            guard ContinuousClock.now < callDeadline else { throw InvestigationError.plannerTimedOut }
            return decision
        }
        // The outer timer already covers a shorter remaining execution window.
        if callDeadline >= deadline { return try await request() }
        return try await withThrowingTaskGroup(of: PlannerDecision.self) { group in
            defer { group.cancelAll() }
            group.addTask(operation: request)
            group.addTask {
                try await Task.sleep(until: callDeadline, clock: .continuous)
                throw InvestigationError.plannerTimedOut
            }
            guard let decision = try await group.next() else { throw CancellationError() }
            return decision
        }
    }
}
