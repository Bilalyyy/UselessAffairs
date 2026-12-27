import Fluent
import Foundation

// The caller owns the SQLite transaction containing the case checkpoint.
// Read the provider before entering this transaction, never during a retry.
// A quota observation alone never creates a Treasury commitment.
@discardableResult
func updateBudget(
    on db: any Database, timestamp: TimeInterval, _ operation: BudgetOperation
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
    return budget.remaining(period)
}
