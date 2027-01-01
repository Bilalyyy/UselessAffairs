import Fluent
import Foundation

// The former clerk used a separate journal in the communications phase.
private let legacyParliamentPrefix = "parliament-"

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
            let rows = try await reservations(for: [investigationID], on: db).sort(\.$id).all()
            // Legacy sittings had their own sequence. Number the merged journal in posting order.
            let merged = rows.contains { $0.investigationID != investigationID }
            let reservations = rows.enumerated().map { index, row in
                TreasuryEntry(number: merged ? index + 1 : row.number,
                              recordedAt: Date(timeIntervalSince1970: row.recordedAt),
                              phase: row.attribution.phase, resource: row.resource, amount: row.amount)
            }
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
            let requested = Set(investigationIDs)
            var totals: [String: CaseExpenditure] = [:]
            let rows = try await reservations(for: investigationIDs, on: db)
                .field(\.$investigationID).field(\.$phase).field(\.$resource).field(\.$amount)
                .all()
            for row in rows {
                // When both IDs are requested, attribute the entry to its parent case exactly once.
                let (parent, phase) = row.attribution
                let id = requested.contains(parent) ? parent : row.investigationID
                totals[id, default: CaseExpenditure()].add(row.amount, for: row.resource, to: phase)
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

    // Include the original debits without rewriting or reposting them.
    private func reservations(for ids: [String], on db: any Database) -> QueryBuilder<TreasuryEntryRecord> {
        let legacy = ids.compactMap(Investigation.sessionID).map { legacyParliamentPrefix + String($0) }
        let query = TreasuryEntryRecord.query(on: db)
        guard !legacy.isEmpty else { return query.filter(\.$investigationID ~~ ids) }
        return query.group(.or) { group in
            group.filter(\.$investigationID ~~ ids)
            group.group(.and) { $0.filter(\.$phase == .communications).filter(\.$investigationID ~~ legacy) }
        }
    }

    func expenditure(in period: BudgetPeriod) async throws -> ServiceExpenditure {
        // Read both ledgers at the same snapshot. Sum posted amounts even if
        // the current tariff has changed since the start of the month.
        try await sqliteTransaction(on: database) { db in
            func reservations(_ resource: TreasuryResource, phase: ExpenditurePhase? = nil) async throws -> ServiceTotal {
                let query = TreasuryEntryRecord.query(on: db)
                    .filter(\.$month == period.month).filter(\.$resource == resource)
                if let phase { query.filter(\.$phase == phase) }
                return try await ServiceTotal(units: query.count(), amount: query.sum(\.$amount) ?? 0)
            }
            func parliamentaryReservations() async throws -> ServiceTotal {
                // Aggregate current postings in SQLite. Only historical identifiers need parsing.
                var total = try await reservations(.deliberation, phase: .parliament)
                let candidates = try await TreasuryEntryRecord.query(on: db)
                    .filter(\.$month == period.month).filter(\.$resource == .deliberation)
                    .filter(\.$phase == .communications).filter(\.$investigationID =~ legacyParliamentPrefix)
                    .field(\.$investigationID).field(\.$phase).field(\.$amount).all()
                for row in candidates where row.attribution.phase == .parliament {
                    total = total.addingReservation(row.amount)
                }
                return total
            }
            func charges(_ service: CivicService) async throws -> ServiceTotal {
                let query = CivicChargeRecord.query(on: db)
                    .filter(\.$month == period.month).filter(\.$service == service)
                return try await ServiceTotal(units: query.sum(\.$units) ?? 0, amount: query.sum(\.$amount) ?? 0)
            }
            return try await ServiceExpenditure(
                narration: charges(.narration), publications: charges(.publication), openings: charges(.opening), ballots: charges(.counting),
                deliberations: reservations(.deliberation), parliament: parliamentaryReservations(),
                refinement: reservations(.deliberation, phase: .refinement), searches: reservations(.search)
            )
        }
    }
}

private extension TreasuryEntryRecord {
    var attribution: (id: String, phase: ExpenditurePhase) {
        guard phase == .communications, investigationID.hasPrefix(legacyParliamentPrefix),
              let day = Int(investigationID.dropFirst(legacyParliamentPrefix.count)), Sitting.isSession(day),
              investigationID == legacyParliamentPrefix + String(day)
        else { return (investigationID, phase) }
        return (Investigation.id(forConsultation: day), .parliament)
    }
}
