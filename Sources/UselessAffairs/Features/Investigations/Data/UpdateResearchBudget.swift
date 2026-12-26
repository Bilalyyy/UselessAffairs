import Fluent
import Foundation

// Both case and account reservations use the same short SQLite transaction.
// Read the provider before entering this transaction, never during a retry.
func updateBudget(
    on db: any Database, timestamp: TimeInterval, _ change: (inout ResearchBudget, BudgetPeriod) throws -> Void
) async throws -> Int {
    let period = BudgetPeriod(Date(timeIntervalSince1970: timestamp))
    let existing = try await ResearchBudgetRecord.find(period.month, on: db)
    let record = existing ?? ResearchBudgetRecord()
    var budget = existing?.ledger ?? ResearchBudget()
    try budget.start(period)
    try change(&budget, period)
    record.id = period.month
    record.ledger = budget
    try await record.save(on: db)
    return budget.remaining(period)
}
