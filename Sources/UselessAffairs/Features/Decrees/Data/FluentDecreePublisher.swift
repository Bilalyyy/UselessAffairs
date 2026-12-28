import Fluent
import Foundation

struct FluentDecreePublisher {
    // The caller owns the transaction so publication and queue removal commit together.
    static func publish(
        _ item: WinningCase, record: InvestigationRecord, at date: Date, noticeTarget: NoticeTarget?, on db: any Database
    ) async throws {
        guard record.snapshot == item.seed else { throw InvestigationError.invalidCheckpoint }
        let reference = PublishedDecree.reference(for: item.day)
        let existing = try await PublishedDecreeRecord.query(on: db).filter(\.$reference == reference).first()
        let content = try Decree(case: item, progress: record.progress, issuedAt: existing?.content?.issuedAt ?? date)
        if let existing {
            guard existing.title == item.seed.question, existing.content == content else {
                throw InvestigationError.invalidCheckpoint
            }
            return
        }

        let row = PublishedDecreeRecord()
        row.reference = reference
        row.title = item.seed.question
        row.content = content
        try await row.create(on: db)
        // The daily bulletin should never replay a backlog of old decrees.
        try await FluentCommunicationOutbox.enqueue(
            .decree(publicationID: row.requireID()), until: date.timeIntervalSince1970 + 86_400,
            target: noticeTarget, on: db
        )
        try await FluentTreasury(database: db).post(.publication, for: item.seed.id, at: date)
    }
}
