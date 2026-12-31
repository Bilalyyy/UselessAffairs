import Foundation

/// Only included credits count. A lower key limit can further restrict the account.
struct SearchQuota: Sendable {
    private static let monthlyLimit = 1_000
    static let maximumAvailable = afterReserve(monthlyLimit)

    private static func afterReserve(_ included: Int) -> Int {
        included - (included + 9) / 10
    }

    let available: Int

    init(limit: Int, used: Int, keyLimit: Int?, keyUsed: Int) throws {
        guard limit >= 0, used >= 0, keyUsed >= 0, (keyLimit ?? 0) >= 0 else {
            throw InvestigationError.invalidQuota
        }
        let included = min(Self.monthlyLimit, limit)
        let account = max(0, Self.afterReserve(included) - min(used, included))
        available = min(account, keyLimit.map { max(0, $0 - keyUsed) } ?? account)
    }
}

struct BudgetPeriod: Sendable {
    let month: Int
    let day: Int
    let daysInMonth: Int
    let sitting: Sitting
    var daysLeft: Int { daysInMonth - day + 1 }

    init(_ date: Date) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        sitting = Sitting(at: date.timeIntervalSince1970)
        month = calendar.component(.year, from: date) * 100 + calendar.component(.month, from: date)
        day = calendar.component(.day, from: date)
        daysInMonth = calendar.range(of: .day, in: .month, for: date)?.count ?? 31
    }
}

/// One ledger per UTC month. A stale remote reading can reduce capacity,
/// but can never refund an uncertain or concurrent local reservation.
struct ResearchBudget: Codable, Sendable {
    static let maximumCredits = 25
    // Allow one decision per search, intake or opposing briefs, and the final ruling.
    static let maximumResearchCalls = maximumCredits + 2
    static let dailyModelCalls = 1_000

    var day = 0
    var available: Int?
    var searchesToday = 0
    var modelCallsToday = 0

    mutating func start(_ period: BudgetPeriod) throws {
        guard period.day >= day else { throw InvestigationError.invalidQuota }
        if day != period.day {
            day = period.day
            searchesToday = 0
            modelCallsToday = 0
        }
    }

    mutating func reconcile(_ quota: SearchQuota) {
        available = min(available ?? quota.available, quota.available)
    }

    func remaining(_ period: BudgetPeriod) -> Int {
        guard let available else { return 0 }
        // Restore today's debits before dividing, then subtract them once.
        return max(0, (available + searchesToday) / period.daysLeft - searchesToday)
    }

    mutating func reserveSearch(_ period: BudgetPeriod) throws {
        guard let available, remaining(period) > 0 else { throw InvestigationError.searchBudgetExceeded }
        self.available = available - 1
        searchesToday += 1
    }

    // Release cumulative shares rather than resetting the allowance on each
    // wake. Unused capacity stays available through the final UTC quarter.
    func availableCalls(in period: BudgetPeriod) -> Int {
        max(0, Self.releasedCalls(through: period.sitting) - modelCallsToday)
    }

    private static func releasedCalls(through sitting: Sitting) -> Int {
        dailyModelCalls * (sitting.indexToday + 1) / Sitting.perDay
    }

    // A legacy case can spend ahead of the paced allowance. Find the first
    // funded sitting without advancing the stored ledger on a public read.
    func deliberationsSuspendedUntil(in period: BudgetPeriod) -> Sitting? {
        guard day == period.day, availableCalls(in: period) == 0 else { return nil }
        var slot = period.sitting.next
        while slot.indexToday != 0 && Self.releasedCalls(through: slot) <= modelCallsToday {
            slot = slot.next
        }
        return slot
    }

    func availableSearches(in period: BudgetPeriod) -> Int {
        let remaining = remaining(period)
        let daily = remaining + searchesToday
        // Open the hour's share at :00, giving the ordinary case first use.
        let hours = period.sitting.indexToday / 4 + 1
        let released = daily * hours / 24
        return max(0, released - searchesToday)
    }

    var canCallModel: Bool { modelCallsToday < Self.dailyModelCalls }

    mutating func reserveModelCall() throws {
        guard canCallModel else { throw InvestigationError.modelBudgetExceeded }
        modelCallsToday += 1
    }
}
