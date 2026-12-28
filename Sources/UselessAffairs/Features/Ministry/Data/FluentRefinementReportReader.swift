import Fluent
import Foundation

struct FluentRefinementReportReader: RefinementReportReader {
    let database: any Database

    func annualReport(at date: Date) async throws -> RefinementReport? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard let interval = calendar.dateInterval(of: .year, for: date) else { return nil }
        let first = Int(interval.start.timeIntervalSince1970 / 86_400)
        let today = Int(date.timeIntervalSince1970 / 86_400)
        let year = calendar.component(.year, from: date)
        return try await sqliteTransaction(on: database) { db in
            // At most one stage per UTC day. No drafts or private assessments leave the register.
            let stages = try await RefinementRecord.query(on: db).field(\.$stage)
                .filter(\.$id >= first).filter(\.$id <= today).all().map(\.stage)
            guard !stages.isEmpty else { return nil }
            let amount = try await TreasuryEntryRecord.query(on: db)
                .filter(\.$month >= year * 100 + 1).filter(\.$month <= year * 100 + 12)
                .filter(\.$recordedAt <= date.timeIntervalSince1970)
                .filter(\.$phase == .refinement).sum(\.$amount) ?? 0
            return RefinementReport(year: year, referred: stages.count, adopted: stages.count { $0 == .adopted },
                                    retained: stages.count { $0 == .retained }, commitments: amount)
        }
    }
}
