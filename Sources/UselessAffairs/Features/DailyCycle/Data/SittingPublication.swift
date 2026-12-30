import Fluent
import Foundation

struct AddSittingPublication: AsyncMigration {
    func prepare(on db: any Database) async throws {
        try await db.transaction { database in
            try await database.schema(ConsultationSchedule.schema).field("ready", .bool).update()
            try await database.schema(CitizenFilingRecord.schema).field("pending", .json).update()
            try await database.schema(MinisterialReviewRecord.schema).field("pending", .json).update()
        }
    }

    func revert(on db: any Database) async throws {
        try await db.transaction { database in
            try await database.schema(MinisterialReviewRecord.schema).deleteField("pending").update()
            try await database.schema(CitizenFilingRecord.schema).deleteField("pending").update()
            try await database.schema(ConsultationSchedule.schema).deleteField("ready").update()
        }
    }
}

extension FluentSessionAgenda {
    /// A sealed answer replaces the inference lease with its publication time.
    /// The pending field fences retries even after that time, until this transaction commits.
    func releaseOrders() async throws {
        try await sqliteTransaction(on: database) { db in
            let time = now()
            let filings = try await CitizenFilingRecord.query(on: db)
                .filter(\.$pending != nil).filter(\.$busyUntil <= time).filter(\.$closedAt == nil)
                .sort(\.$busyUntil).limit(8).all()
            for row in filings {
                row.answer = row.pending
                row.pending = nil
                row.busyUntil = 0
                row.closedAt = time
                try await row.update(on: db)
            }
            // A citizen order can change the record between deliberation and publication.
            let reviews = try await MinisterialReviewRecord.query(on: db)
                .filter(\.$pending != nil).filter(\.$busyUntil <= time).filter(\.$closedAt == nil)
                .limit(8).all()
            for row in reviews {
                guard let pending = row.pending else { continue }
                let count = try await CitizenFilingRecord.query(on: db)
                    .filter(\.$publicationID == row.publicationID).filter(\.$answer != nil).count()
                try await row.close(count == row.revision ? pending : .superseded, at: time, on: db)
            }
        }
    }
}
