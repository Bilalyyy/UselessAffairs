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

    // Called only in the transaction that first performs the service. The
    // unique case/service constraint rejects a second posting even months later.
    func post(_ event: CivicEvent, for investigationID: String, at date: Date) async throws {
        guard let charge = event.charge(at: date) else { return }
        let row = CivicChargeRecord()
        row.investigationID = investigationID
        row.service = charge.service
        row.recordedAt = charge.recordedAt.timeIntervalSince1970
        row.month = BudgetPeriod(charge.recordedAt).month
        row.units = charge.units
        row.amount = charge.amount
        try await row.create(on: database)
    }

    func journal(for investigationID: String) async throws -> CaseJournal {
        try await sqliteTransaction(on: database) { db in
            let reservations = try await TreasuryEntryRecord.query(on: db)
                .filter(\.$investigationID == investigationID)
                .sort(\.$number).all().map(\.entry)
            let charges = try await CivicChargeRecord.query(on: db)
                .filter(\.$investigationID == investigationID)
                .sort(\.$id).all().map { row in
                    CivicCharge(service: row.service, recordedAt: Date(timeIntervalSince1970: row.recordedAt),
                                units: row.units, amount: row.amount)
                }
            return CaseJournal(reservations: reservations, charges: charges)
        }
    }

    func expenditures(for investigationIDs: [String]) async throws -> [String: CaseExpenditure] {
        guard !investigationIDs.isEmpty else { return [:] }
        return try await sqliteTransaction(on: database) { db in
            var totals: [String: CaseExpenditure] = [:]
            let rows = try await TreasuryEntryRecord.query(on: db)
                .filter(\.$investigationID ~~ investigationIDs)
                .field(\.$investigationID).field(\.$phase).field(\.$resource).field(\.$amount)
                .all()
            for row in rows {
                totals[row.investigationID, default: CaseExpenditure()].add(row.amount, for: row.resource, to: row.phase)
            }
            let charges = try await CivicChargeRecord.query(on: db)
                .filter(\.$investigationID ~~ investigationIDs)
                .field(\.$investigationID).field(\.$service).field(\.$amount).all()
            for row in charges {
                totals[row.investigationID, default: CaseExpenditure()].add(row.amount, for: row.service)
            }
            return totals
        }
    }

    func expenditure(in period: BudgetPeriod) async throws -> ServiceExpenditure {
        // Read both ledgers at the same snapshot. Sum posted amounts even if
        // the current tariff has changed since the start of the month.
        try await sqliteTransaction(on: database) { db in
            func reservations(_ resource: TreasuryResource) async throws -> ServiceTotal {
                let query = TreasuryEntryRecord.query(on: db)
                    .filter(\.$month == period.month).filter(\.$resource == resource)
                return try await ServiceTotal(units: query.count(), amount: query.sum(\.$amount) ?? 0)
            }
            func charges(_ service: CivicService) async throws -> ServiceTotal {
                let query = CivicChargeRecord.query(on: db)
                    .filter(\.$month == period.month).filter(\.$service == service)
                return try await ServiceTotal(units: query.sum(\.$units) ?? 0, amount: query.sum(\.$amount) ?? 0)
            }
            return try await ServiceExpenditure(
                publications: charges(.publication), openings: charges(.opening), ballots: charges(.counting),
                deliberations: reservations(.deliberation), searches: reservations(.search)
            )
        }
    }
}

private extension TreasuryEntryRecord {
    var entry: TreasuryEntry {
        TreasuryEntry(number: number, recordedAt: Date(timeIntervalSince1970: recordedAt),
                      phase: phase, resource: resource, amount: amount)
    }
}
