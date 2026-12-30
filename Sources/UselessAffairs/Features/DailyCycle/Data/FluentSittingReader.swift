import Fluent
import Foundation

struct FluentSittingReader: SittingReader {
    let database: any Database
    private typealias Entry = SittingBoard.Entry

    func board(at time: TimeInterval) async throws -> SittingBoard {
        try await sqliteTransaction(on: database) { db in
            var entries = try await self.ordinary(at: time, on: db)
            entries += try await citizenHearings(at: time, on: db)
            if let review = try await ministerialHearing(at: time, on: db) { entries.append(review) }
            let period = BudgetPeriod(Date(timeIntervalSince1970: time))
            let budget = try await ResearchBudgetRecord.find(period.month, on: db)?.ledger
            return try await SittingBoard(
                time: time, deliberationsSuspendedUntil: budget?.deliberationsSuspendedUntil(in: period),
                entries: entries, decisions: recentDecisions(on: db)
            )
        }
    }

    private func citizenHearings(at time: TimeInterval, on db: any Database) async throws -> [Entry] {
        let hearings = try await CitizenFilingRecord.query(on: db)
            .join(AppointmentRecord.self, on: \CitizenFilingRecord.$id == \AppointmentRecord.$id)
            .join(PublishedDecreeRecord.self, on: \CitizenFilingRecord.$publicationID == \PublishedDecreeRecord.$id)
            .field(\.$publicationID).field(\.$motion).field(\.$attempts).field(\.$busyUntil).field(\.$pending)
            .field(AppointmentRecord.self, \.$bookedFor).field(AppointmentRecord.self, \.$calledIn)
            .field(PublishedDecreeRecord.self, \.$title)
            .filter(\.$closedAt == nil).sort(AppointmentRecord.self, \.$bookedFor).limit(6).all()
        return try hearings.map { row in
            let slot = try row.joined(AppointmentRecord.self)
            let title = try row.joined(PublishedDecreeRecord.self).title
            let state = Self.state(slot, row.attempts, row.busyUntil, sealed: row.pending != nil, time: time)
            return Entry(date: Sitting.start(of: slot.bookedFor), procedure: row.motion.procedure,
                         question: title, state: state, publication: row.publicationID)
        }
    }

    private func ministerialHearing(at time: TimeInterval, on db: any Database) async throws -> Entry? {
        guard let review = try await MinisterialReviewRecord.query(on: db)
            .join(AppointmentRecord.self, on: \MinisterialReviewRecord.$id == \AppointmentRecord.$id)
            .field(\.$attempts).field(\.$busyUntil).field(\.$pending)
            .field(AppointmentRecord.self, \.$bookedFor).field(AppointmentRecord.self, \.$calledIn)
            .filter(\.$closedAt == nil).first() else { return nil }
        let slot = try review.joined(AppointmentRecord.self)
        return Entry(date: Sitting.start(of: slot.bookedFor), procedure: .exOfficio,
                     question: "Review of earlier ministerial decisions",
                     state: Self.state(slot, review.attempts, review.busyUntil,
                                       sealed: review.pending != nil, time: time))
    }

    // Read titles from joined decrees without loading the debates, evidence and charges.
    // A private dismissal never contributes a title, timestamp or reason.
    private func recentDecisions(on db: any Database) async throws -> [Entry] {
        let limit = 5
        var decisions: [Entry] = []
        let decrees = try await PublishedDecreeRecord.query(on: db)
            .filter(\.$content != nil).sort(\.$id, .descending).limit(limit).all()
        for row in decrees {
            guard let date = row.content?.issuedAt else { continue }
            decisions.append(Entry(date: date.timeIntervalSince1970, procedure: .ordinary,
                                   question: row.title, state: .issued, publication: try row.requireID()))
        }
        let issued = try await CitizenFilingRecord.query(on: db)
            .join(PublishedDecreeRecord.self, on: \CitizenFilingRecord.$publicationID == \PublishedDecreeRecord.$id)
            .field(\.$publicationID).field(\.$motion).field(\.$closedAt)
            .field(PublishedDecreeRecord.self, \.$title)
            .filter(\.$answer != nil).sort(\.$closedAt, .descending).limit(limit).all()
        for row in issued {
            guard let date = row.closedAt else { continue }
            decisions.append(Entry(date: date, procedure: row.motion.procedure,
                                   question: try row.joined(PublishedDecreeRecord.self).title,
                                   state: .issued, publication: row.publicationID))
        }
        let orders = try await MinisterialReviewRecord.query(on: db)
            .join(PublishedDecreeRecord.self, on: \MinisterialReviewRecord.$publicationID == \PublishedDecreeRecord.$id)
            .field(\.$publicationID).field(\.$revision).field(\.$resolution).field(\.$closedAt)
            .field(PublishedDecreeRecord.self, \.$title)
            .filter(\.$closedAt != nil).sort(\.$closedAt, .descending).limit(16).all()
        for row in orders {
            guard case .issued = row.resolution, let date = row.closedAt else { continue }
            decisions.append(Entry(date: date, procedure: .exOfficio,
                                   question: try row.joined(PublishedDecreeRecord.self).title,
                                   state: .issued, publication: row.publicationID, revision: row.revision))
        }
        return Array(decisions.sorted { $0.date > $1.date }.prefix(limit))
    }

    private static func state(_ slot: AppointmentRecord, _ attempts: Int, _ busyUntil: TimeInterval,
                              sealed: Bool, time: TimeInterval) -> Entry.State {
        if sealed { return .sealed }
        if attempts > 0 { return busyUntil > time ? .examining : .retry }
        return slot.calledIn == nil ? .scheduled : .referred
    }

    private func ordinary(at time: TimeInterval, on db: any Database) async throws -> [Entry] {
        let rows = try await ConsultationSchedule.query(on: db)
            .join(ConsultationRecord.self, on: \ConsultationSchedule.$id == \ConsultationRecord.$id)
            .field(\.$id).field(\.$ready).field(ConsultationRecord.self, \.$poll)
            .filter(\.$suspension == nil).sort(\.$id, .descending).limit(6).all()
        let ids = try rows.map { Investigation.id(forConsultation: try $0.requireID()) }
        guard !ids.isEmpty else { return [] }
        let opened = try await InvestigationRecord.query(on: db).field(\.$id).filter(\.$id ~~ ids).all()
        // A time boundary alone does not prove that a worker has examined the file.
        let activity = try await TreasuryEntryRecord.query(on: db)
            .field(\.$investigationID).unique().filter(\.$investigationID ~~ ids)
            .filter(\.$phase == .investigation).all()
        let examined = Set(activity.map(\.investigationID))
        let files = Set(opened.compactMap(\.id))
        var result: [Entry] = []
        for row in rows {
            let poll = try row.joined(ConsultationRecord.self).poll
            if poll.isOpen(at: time) {
                result.append(Entry(date: poll.closes, procedure: .ordinary, question: "Public consultation",
                                    state: .voting, consultation: poll.day))
            } else if let report = poll.report(at: time) {
                let id = Investigation.id(forConsultation: poll.day)
                let state: Entry.State
                if row.ready == true { state = .sealed }
                else if examined.contains(id) { state = .examining }
                else if files.contains(id) { state = .referred }
                else { state = .scheduled }
                result.append(Entry(date: poll.closes, procedure: .ordinary, question: report.winner.question,
                                    state: state, consultation: poll.day))
            }
        }
        return result
    }
}
