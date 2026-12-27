import Fluent
import Foundation

struct FluentTreasury: TreasuryJournal, CaseExpenditureReader, MonthlyExpenditureReader {
    let database: any Database

    // Called on the caller's transaction after reserving the quota. A collision
    // must also roll back the quota and the corresponding case checkpoint.
    func post(_ posting: TreasuryPosting, period: BudgetPeriod, at timestamp: TimeInterval) async throws {
        let last = try await TreasuryEntryRecord.query(on: database)
            .filter(\.$investigationID == posting.investigationID).max(\.$number)
        let row = TreasuryEntryRecord()
        row.investigationID = posting.investigationID
        row.number = (last ?? 0) + 1
        row.recordedAt = timestamp
        row.month = period.month
        row.day = period.day
        row.slot = posting.slot
        row.phase = posting.phase
        row.resource = posting.resource
        row.amount = posting.resource.rate
        try await row.create(on: database)
    }

    func journal(for investigationID: String) async throws -> [TreasuryEntry] {
        try await TreasuryEntryRecord.query(on: database)
            .filter(\.$investigationID == investigationID)
            .sort(\.$number).all().map(\.entry)
    }

    func expenditures(for investigationIDs: [String]) async throws -> [String: CaseExpenditure] {
        guard !investigationIDs.isEmpty else { return [:] }
        let rows = try await TreasuryEntryRecord.query(on: database)
            .filter(\.$investigationID ~~ investigationIDs)
            .field(\.$investigationID).field(\.$phase).field(\.$resource).field(\.$amount)
            .all()
        var totals: [String: CaseExpenditure] = [:]
        for row in rows {
            totals[row.investigationID, default: CaseExpenditure()].add(row.amount, for: row.resource, to: row.phase)
        }
        return totals
    }

    func expenditure(in period: BudgetPeriod) async throws -> ServiceExpenditure {
        // Both sums must come from the same snapshot, even while a worker posts.
        try await sqliteTransaction(on: database) { db in
            func total(for resource: TreasuryResource) async throws -> Int {
                try await TreasuryEntryRecord.query(on: db)
                    .filter(\.$month == period.month).filter(\.$resource == resource)
                    .sum(\.$amount) ?? 0
            }
            return try await ServiceExpenditure(deliberations: total(for: .deliberation), searches: total(for: .search))
        }
    }
}

private extension TreasuryEntryRecord {
    var entry: TreasuryEntry {
        TreasuryEntry(number: number, recordedAt: Date(timeIntervalSince1970: recordedAt),
                      phase: phase, resource: resource, amount: amount)
    }
}
