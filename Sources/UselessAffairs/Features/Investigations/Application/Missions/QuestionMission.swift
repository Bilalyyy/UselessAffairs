/// The first decision selects a method and a sequence of local tools.
/// Evidence can make a planned operation redundant, but cannot authorize
/// a different method or expand the original scope. Web research can refine its query.
struct QuestionMission: InvestigationMission {
    let guidance = """
    Judge the Ministry's remit. Admit harmless, absurd curiosities with little practical value.
    Decline practical, high-stakes or harmful requests. Clarify ambiguous topics.
    Give a brief public reason, not private reasoning. For admitted questions propose the
    shortest ordered list of available tools, even if observations are missing.
    Use [] for unsupported questions or non-admission. Never invent observations.
    Tally alone finds modes. Hyphen comparisons require an earlier ASCII count.
    """

    func eligibleActions(in progress: InvestigationProgress) -> [InvestigationAction] {
        progress.steps.isEmpty ? [.assessQuestion] : []
    }

    func facts(in progress: InvestigationProgress) -> [String: Int] { [:] }

    func execute(_ action: InvestigationAction, on observations: [String]) throws -> InvestigationStep {
        // Intake requires a validated structured decision, never a bare tool name.
        throw InvestigationError.invalidAction(action)
    }
}
