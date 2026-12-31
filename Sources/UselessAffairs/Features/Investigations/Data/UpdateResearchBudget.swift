import Fluent
import Foundation

// The caller owns the SQLite transaction containing the case checkpoint.
// Read the provider before entering this transaction, never during a retry.
// A quota observation alone never creates a Treasury commitment.
@discardableResult
func updateBudget(
    on db: any Database, timestamp: TimeInterval, _ operation: BudgetOperation, session: Bool = false,
    closingCalls: Int = 1
) async throws -> Int {
    let period = BudgetPeriod(Date(timeIntervalSince1970: timestamp))
    let existing = try await ResearchBudgetRecord.find(period.month, on: db)
    let record = existing ?? ResearchBudgetRecord()
    var budget = existing?.ledger ?? ResearchBudget()
    if let posting = try budget.apply(operation, in: period) {
        try await FluentTreasury(database: db).post(posting, period: period, at: timestamp)
    }
    record.id = period.month
    record.ledger = budget
    try await record.save(on: db)
    // Keep enough calls to close the case after planning a search.
    let calls = session ? budget.availableCalls(in: period) : ResearchBudget.dailyModelCalls - budget.modelCallsToday
    guard calls > closingCalls else { return 0 }
    return session ? budget.availableSearches(in: period) : budget.remaining(period)
}
