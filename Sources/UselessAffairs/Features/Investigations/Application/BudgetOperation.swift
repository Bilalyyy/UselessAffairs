enum BudgetOperation: Sendable {
    case reconcile(SearchQuota)
    case editorialCall(day: Int)
    case refinement(day: Int)
    case gazette(start: Int)
    case investigate(id: String, resource: TreasuryResource)
}

extension ResearchBudget {
    // The future winning case carries the entire cost of its edition, including
    // rejected candidates. No second debit is due when the winner takes over.
    mutating func apply(_ operation: BudgetOperation, in period: BudgetPeriod) throws -> TreasuryPosting? {
        try start(period)
        let phase: ExpenditurePhase
        let investigationID: String
        let resource: TreasuryResource
        switch operation {
        case .reconcile(let quota):
            reconcile(quota)
            return nil
        case .editorialCall(let day):
            investigationID = Investigation.id(forConsultation: day)
            phase = .selection
            resource = .deliberation
        case .refinement(let day):
            investigationID = "refinement-\(day)"
            phase = .refinement
            resource = .deliberation
        case .gazette(let start):
            investigationID = "gazette-\(start)"
            phase = .communications
            resource = .deliberation
        case .investigate(let id, let kind):
            investigationID = id
            phase = .investigation
            resource = kind
        }

        let paced = Investigation.sessionID(investigationID) != nil
        let slot: Int
        switch resource {
        case .deliberation:
            if paced && availableCalls(in: period) == 0 { throw InvestigationError.modelBudgetExceeded }
            try reserveModelCall()
            slot = modelCallsToday
        case .search:
            if paced && availableSearches(in: period) == 0 { throw InvestigationError.searchBudgetExceeded }
            try reserveSearch(period)
            slot = searchesToday
        }
        return TreasuryPosting(investigationID: investigationID, phase: phase, resource: resource, slot: slot)
    }
}
