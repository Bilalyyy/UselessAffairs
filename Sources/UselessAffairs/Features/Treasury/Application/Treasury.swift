import Foundation

enum ExpenditurePhase: String, Codable, Sendable {
    case selection, investigation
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

struct CaseExpenditure: Sendable, Equatable {
    // Selection and investigation share this ceiling. Deliberations are billed separately.
    static let researchCeiling = ResearchBudget.maximumCredits * TreasuryResource.search.rate

    // A phase that predates the journal has no recorded amount.
    private var amounts: [ExpenditurePhase: Int] = [:]
    private(set) var deliberations = 0
    private(set) var searches = 0
    var selection: Int? { amounts[.selection] }
    var investigation: Int? { amounts[.investigation] }
    var total: Int { amounts.values.reduce(0, +) }

    init(_ entries: [TreasuryEntry] = []) {
        for entry in entries {
            add(entry.amount, for: entry.resource, to: entry.phase)
        }
    }

    mutating func add(_ amount: Int, for resource: TreasuryResource, to phase: ExpenditurePhase) {
        // Count reservations directly. Historical tariffs can differ from today's rates.
        switch resource {
        case .deliberation: deliberations += 1
        case .search: searches += 1
        }
        amounts[phase, default: 0] += amount
    }
}

struct ServiceExpenditure: Sendable, Equatable {
    let deliberations: Int
    let searches: Int
    var total: Int { deliberations + searches }
}

protocol TreasuryJournal: Sendable {
    func journal(for investigationID: String) async throws -> [TreasuryEntry]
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
    var authorized: Int { deliberationCeiling + researchCeiling }
}

struct ReadMonthlyStatement: Sendable {
    let reader: any MonthlyExpenditureReader

    func callAsFunction(at date: Date) async throws -> MonthlyStatement {
        let period = BudgetPeriod(date)
        return try await MonthlyStatement(period: period, expenditure: reader.expenditure(in: period))
    }
}
