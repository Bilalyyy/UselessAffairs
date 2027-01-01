import Foundation

enum ExpenditurePhase: String, Codable, Sendable {
    case selection, investigation, refinement, communications, parliament
}

enum TreasuryResource: String, Codable, Sendable {
    case deliberation, search

    // Schedule of charges in whole Ministerial Dollars per committed quota unit.
    // Each posting carries its own amount so later tariffs cannot reprice it.
    var rate: Int {
        switch self {
        case .deliberation: 1_000
        case .search: 2_500
        }
    }
}

struct TreasuryEntry: Sendable, Equatable {
    let number: Int
    let recordedAt: Date
    let phase: ExpenditurePhase
    let resource: TreasuryResource
    let amount: Int
}

struct CaseJournal: Sendable {
    let reservations: [TreasuryEntry]
    let charges: [CivicCharge]
    var isEmpty: Bool { reservations.isEmpty && charges.isEmpty }
}

struct CaseExpenditure: Sendable, Equatable {
    // Selection and investigation share this ceiling. Deliberations are billed separately.
    static let researchCeiling = ResearchBudget.maximumCredits * TreasuryResource.search.rate

    // A phase that predates the journal has no recorded amount.
    private var amountsByPhase: [ExpenditurePhase: Int] = [:]
    private(set) var deliberations = ServiceTotal(units: 0, amount: 0)
    private(set) var searches = ServiceTotal(units: 0, amount: 0)
    private(set) var consultation: Int?
    private(set) var publication: Int?

    var hasReservations: Bool { !amountsByPhase.isEmpty }
    var selection: Int? { amountsByPhase[.selection] }
    var refinement: Int? { amountsByPhase[.refinement] }
    var investigation: Int? { amountsByPhase[.investigation] }
    private(set) var narration: Int?
    var parliament: Int? {
        guard amountsByPhase[.parliament] != nil || narration != nil else { return nil }
        return (amountsByPhase[.parliament] ?? 0) + (narration ?? 0)
    }
    var ministerialDeliberations: Int { deliberations.amount - (amountsByPhase[.parliament] ?? 0) }
    var total: Int { amountsByPhase.values.reduce(0, +) + (consultation ?? 0) + (publication ?? 0) + (narration ?? 0) }

    init() {}

    init(_ journal: CaseJournal) {
        for entry in journal.reservations {
            add(entry.amount, for: entry.resource, to: entry.phase)
        }
        for charge in journal.charges {
            add(charge.amount, for: charge.service)
        }
    }

    mutating func add(_ amount: Int, for service: CivicService) {
        switch service {
        case .opening, .counting: consultation = (consultation ?? 0) + amount
        case .narration: narration = (narration ?? 0) + amount
        case .publication: publication = (publication ?? 0) + amount
        }
    }

    mutating func add(_ amount: Int, for resource: TreasuryResource, to phase: ExpenditurePhase) {
        // Resource and phase totals describe the same postings. Only phases feed the case total.
        switch resource {
        case .deliberation: deliberations = deliberations.addingReservation(amount)
        case .search: searches = searches.addingReservation(amount)
        }
        amountsByPhase[phase, default: 0] += amount
    }
}

struct ServiceTotal: Sendable, Equatable {
    let units: Int
    let amount: Int

    func addingReservation(_ postedAmount: Int) -> Self {
        Self(units: units + 1, amount: amount + postedAmount)
    }

    // A change of tariff can make the posted amount differ from today's quote.
    func matches(rate: Int) -> Bool {
        let (quoted, overflow) = units.multipliedReportingOverflow(by: rate)
        return !overflow && amount == quoted
    }
}

struct ServiceExpenditure: Sendable, Equatable {
    let narration: ServiceTotal
    let publications: ServiceTotal
    let openings: ServiceTotal
    let ballots: ServiceTotal
    // Parliament and refinement are subsets of deliberations. Only the inclusive
    // amount feeds the division total, regardless of the outcome of each attempt.
    let deliberations: ServiceTotal
    let parliament: ServiceTotal
    let refinement: ServiceTotal
    let searches: ServiceTotal

    var ministerialDeliberations: ServiceTotal {
        ServiceTotal(
            units: deliberations.units - parliament.units - refinement.units,
            amount: deliberations.amount - parliament.amount - refinement.amount
        )
    }

    var administration: Int { publications.amount + narration.amount }
    var consultation: Int { openings.amount + ballots.amount }
    var research: Int { deliberations.amount + searches.amount }
    var total: Int { administration + consultation + research }
}

protocol TreasuryJournal: Sendable {
    func journal(for investigationID: String) async throws -> CaseJournal
}

protocol CaseExpenditureReader: Sendable {
    func expenditures(for investigationIDs: [String]) async throws -> [String: CaseExpenditure]
}

protocol MonthlyExpenditureReader: Sendable {
    func expenditure(in period: BudgetPeriod) async throws -> ServiceExpenditure
}

struct MonthlyStatement: Sendable {
    let period: BudgetPeriod
    let expenditure: ServiceExpenditure

    // A monthly authorization is an upper bound. Daily capacity lapses at
    // midnight and external usage can further reduce available credits.
    var deliberationCeiling: Int {
        period.daysInMonth * ResearchBudget.dailyModelCalls * TreasuryResource.deliberation.rate
    }
    var researchCeiling: Int { SearchQuota.maximumAvailable * TreasuryResource.search.rate }
    var authorizedResearch: Int { deliberationCeiling + researchCeiling }
}

struct ReadMonthlyStatement: Sendable {
    let reader: any MonthlyExpenditureReader

    func callAsFunction(at date: Date) async throws -> MonthlyStatement {
        let period = BudgetPeriod(date)
        return try await MonthlyStatement(period: period, expenditure: reader.expenditure(in: period))
    }
}
