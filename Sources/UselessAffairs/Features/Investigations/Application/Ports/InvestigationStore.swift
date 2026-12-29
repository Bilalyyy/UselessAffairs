struct InvestigationSession: Sendable {
    let investigation: Investigation
    let progress: InvestigationProgress
    let token: String
    let modelUsage: ModelUsage
}

protocol InvestigationStore: Sendable {
    var heartbeatInterval: Duration { get }
    func reconcile(_ quota: SearchQuota, in session: InvestigationSession) async throws -> Int
    /// Recheck this advisory decision atomically when saving an open decree.
    func mayAbstain(in session: InvestigationSession) async throws -> Bool
    func renew(_ session: InvestigationSession) async throws
    func updateUsage(from expected: ModelUsage, to usage: ModelUsage, in session: InvestigationSession) async throws

    /// Use the supplied snapshot only when creating a case. Completed cases are read-only.
    func acquire(_ seed: Investigation) async throws -> InvestigationSession
    /// Commit the evidence and the transition together, only for the current lease.
    func save(_ progress: InvestigationProgress, in session: InvestigationSession) async throws
    /// Retain the failed decision number independently of the rotating incident log.
    func markBlockedSearch(step: Int, in session: InvestigationSession) async throws
    func release(_ session: InvestigationSession) async throws
}
