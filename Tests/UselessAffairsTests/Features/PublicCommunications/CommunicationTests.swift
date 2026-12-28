import Fluent
import Foundation
import Testing
import VaporTesting
@testable import UselessAffairs

actor RecordingPage: CommunicationDestination {
    let channelID = "test-page"
    private(set) var drafts = [String]()
    private(set) var reads = 0
    var failRead = false
    var failWrite = false

    func simulateFailure(read: Bool = false, write: Bool = false) {
        failRead = read
        failWrite = write
    }

    func verifyPage() throws {
        reads += 1
        if failRead { throw CommunicationError.invalidChannel }
    }

    private(set) var submissions = [String]()

    func deliver(_ text: String, mode: CommunicationMode) throws -> String {
        if mode == .publish {
            submissions.append(text)
            if failWrite { throw ConnectorError.transportFailure }
            return "post-1"
        }
        drafts.append(text)
        if failWrite { throw ConnectorError.transportFailure }
        return "draft-\(drafts.count)"
    }

    func office(_ app: Application, at time: TimeInterval) -> PrepareCommunications {
        PrepareCommunications(
            outbox: FluentCommunicationOutbox(database: app.db), destination: self,
            ballots: FluentConsultations(database: app.db),
            register: ReadDecreeRegister(
                reader: FluentPublishedDecreeReader(database: app.db), treasury: FluentTreasury(database: app.db)
            ),
            origin: PublicOrigin("https://ministry.example.org"), now: { time }
        )
    }
}

struct CommunicationTests {
    private let opening = PressEvent.opening(day: 42)

    private func prepare(_ app: Application) async throws {
        try await prepare(app, target: nil)
    }

    private func prepare(_ app: Application, target: NoticeTarget?) async throws {
        try await configureDatabase(app)
        try await app.autoMigrate()
        let row = ConsultationRecord()
        row.id = 42
        row.signingKey = Data(repeating: 0, count: 32)
        row.poll = try Consultation(day: 42, options: [
            .init(id: 9, question: "Zebra crossings?", fictionalExhibit: "Private attachment"),
            .init(id: 3, question: "Bureaucracy?"), .init(id: 4, question: "Apples?")
        ], now: 0, duration: 3_600)
        _ = try row.poll.cast(9, duplicate: false, at: 1)
        try await row.create(on: app.db)
        try await FluentCommunicationOutbox.enqueue(opening, until: 3_600, target: target, on: app.db)
    }

    @Test func rankingTurnoutAndExhibitsStayOutOfTheDraft() async throws {
        try await withApp(configure: prepare) { app async throws -> Void in
            let page = RecordingPage()
            let office = await page.office(app, at: 10)
            #expect((try await office()).drafted == 1)
            let text = try #require(await page.drafts.first)
            #expect(text.contains("1. Apples?\n2. Bureaucracy?\n3. Zebra crossings?"))
            #expect(text.contains("1970-01-01 01:00 UTC"))
            #expect(text.hasSuffix("https://ministry.example.org/consultations/42"))
            #expect(!text.contains("attachment"))
            #expect(!text.contains("turnout"))
            let record = try #require(try await CommunicationRecord.find(opening.key, on: app.db))
            #expect(record.state == .drafted)
            #expect(record.channel == page.channelID)
            #expect(record.draftID == "draft-1")
            #expect((try await office()).drafted == 0)
            #expect(await page.reads == 1)
        }
    }

    @Test func sealedRankingAndLiveVotesCannotChangeTheText() throws {
        let options = [BallotOption(id: 9, question: "Zebra crossings?"),
                       BallotOption(id: 3, question: "Bureaucracy?"),
                       BallotOption(id: 4, question: "Apples?")]
        let first = try Consultation(day: 42, options: options, now: 0, duration: 60)
        var second = try Consultation(day: 42, options: options.reversed(), now: 0, duration: 60)
        for _ in 0..<7 { _ = try second.cast(3, duplicate: false, at: 20) }
        let text = PressNotice.opening(first, origin: nil)
        #expect(text == PressNotice.opening(second, origin: nil))
        #expect(!text.contains("https://"))
        #expect(!text.contains("/consultations"))
    }

    @Test func closedNoticesExpireWithoutContactingBuffer() async throws {
        try await withApp(configure: prepare) { app async throws -> Void in
            let page = RecordingPage()
            let office = await page.office(app, at: 3_600)
            #expect((try await office()).drafted == 0)
            #expect(await page.reads == 0)
            #expect(try await CommunicationRecord.find(opening.key, on: app.db)?.state == .expired)
        }
    }

    @Test func readFailuresCanRecoverButAmbiguousWritesAreNeverReplayed() async throws {
        try await withApp(configure: prepare) { app async throws -> Void in
            let page = RecordingPage()
            let office = await page.office(app, at: 10)
            await page.simulateFailure(read: true)
            await #expect(throws: CommunicationError.invalidChannel) { try await office() }
            #expect(try await CommunicationRecord.find(opening.key, on: app.db)?.state == .pending)
            await page.simulateFailure(write: true)
            let waiting = await page.office(app, at: 309)
            #expect((try await waiting()).drafted == 0)
            #expect(await page.reads == 1)
            let retry = await page.office(app, at: 310)
            #expect((try await retry()).unconfirmed == opening)
            #expect(try await CommunicationRecord.find(opening.key, on: app.db)?.state == .reserved)
            await page.simulateFailure()
            let restart = await page.office(app, at: 311)
            #expect((try await restart()).drafted == 0)
            #expect(await page.drafts.count == 1)
        }
    }

    @Test func staleWakeRespectsANewerDeferralAndTheClosingTime() async throws {
        try await withApp(configure: prepare) { app async throws -> Void in
            let outbox = FluentCommunicationOutbox(database: app.db)
            let batch = try await outbox.pending(at: 10)
            #expect(batch.map(\.event) == [opening])
            try await outbox.deferVerification(of: batch.map(\.event), at: 11)
            #expect(try await !outbox.reserve(opening, channel: "page", mode: .draft, at: 12))
            #expect(try await outbox.pending(at: 311) == batch)
            try await outbox.deferVerification(of: batch.map(\.event), at: 311)
            #expect(try await outbox.pending(at: 2_110).isEmpty)
            #expect(try await outbox.pending(at: 2_111) == batch)
            #expect(try await !outbox.reserve(opening, channel: "page", mode: .draft, at: 3_600))
        }
    }

    @Test func overlappingWakesCannotCreateDuplicateDrafts() async throws {
        try await withApp(configure: prepare) { app async throws -> Void in
            let page = RecordingPage()
            let office = await page.office(app, at: 10)
            async let first = office()
            async let second = office()
            let results = try await [first, second]
            #expect(results.map(\.drafted).reduce(0, +) == 1)
            #expect(await page.drafts.count == 1)
        }
    }

    @Test func failedTransactionsLeaveNoAnnouncement() async throws {
        try await withApp(configure: prepare) { app async throws -> Void in
            let event = PressEvent.decree(publicationID: 1)
            await #expect(throws: CommunicationError.invalidReservation) {
                try await sqliteTransaction(on: app.db) { db in
                    try await FluentCommunicationOutbox.enqueue(event, until: 100, on: db)
                    throw CommunicationError.invalidReservation
                }
            }
            #expect(try await CommunicationRecord.find(event.key, on: app.db) == nil)
        }
    }

    @Test func upgradePreservesDraftReceiptsAndNeverAuthorizesPendingEvents() async throws {
        try await withApp(configure: prepare) { app async throws -> Void in
            let page = RecordingPage()
            let office = await page.office(app, at: 10)
            #expect((try await office()).drafted == 1)
            let decree = PressEvent.decree(publicationID: 2)
            try await FluentCommunicationOutbox.enqueue(decree, until: 600, on: app.db)
            // Keep both schema changes on one SQLite connection. Another pooled
            // connection can still have the pre-rollback schema cached at prepare time.
            try await app.db.withConnection { db in
                let migration = AddCommunicationDelivery()
                try await migration.revert(on: db)
                let legacy = try await CommunicationRecord.query(on: db)
                    .field(\.$draftID).filter(\.$id == opening.key).first()
                #expect(legacy?.draftID == "draft-1")
                try await migration.prepare(on: db)
            }
            let row = try #require(try await CommunicationRecord.find(opening.key, on: app.db))
            #expect(row.state == .drafted)
            #expect(row.draftID == "draft-1")
            let pending = try await FluentCommunicationOutbox(database: app.db).pending(at: 20)
            #expect(pending == [PendingNotice(event: decree, target: nil)])
        }
    }

    @Test func publicModeNeedsAnExplicitSettingAndOrigin() throws {
        let origin = try #require(PublicOrigin("https://ministry.example.org"))
        #expect(try CommunicationMode(setting: nil, origin: origin) == .draft)
        #expect(try CommunicationMode(setting: "draft", origin: nil) == .draft)
        for invalid in ["", "yes", "Publish", " publish"] {
            #expect(throws: CommunicationError.invalidConfiguration) {
                try CommunicationMode(setting: invalid, origin: origin)
            }
        }
        #expect(throws: CommunicationError.invalidConfiguration) {
            try CommunicationMode(setting: "publish", origin: nil)
        }
        let page = "112233445566778899aabbcc"
        #expect(CommunicationSettings(channel: "invalid", mode: "publish", origin: origin).noticeTarget == nil)
        #expect(CommunicationSettings(channel: page, mode: "publish", origin: nil).noticeTarget?.mode == .draft)
        #expect(CommunicationSettings(channel: page, mode: "publish", origin: origin).noticeTarget?.mode == .publish)
        #expect(CommunicationSettings(channel: page, mode: nil, origin: nil).noticeTarget == .init(channel: page, mode: .draft))
    }

    @Test(arguments: [
        nil, NoticeTarget(channel: "test-page", mode: .draft),
        NoticeTarget(channel: "another-page", mode: .draft), NoticeTarget(channel: "another-page", mode: .publish)
    ])
    func turningOnPublicationCannotPromoteEarlierOrMismatchedNotices(target: NoticeTarget?) async throws {
        try await withApp(configure: { try await prepare($0, target: target) }) { app async throws -> Void in
            let page = RecordingPage()
            var office = await page.office(app, at: 10)
            office.mode = .publish
            office.verifyRecord = { _, _ in Issue.record("Unexpected public check") }
            let outbox = FluentCommunicationOutbox(database: app.db)
            #expect(try await !outbox.reserve(opening, channel: page.channelID, mode: .publish, at: 10))
            let mismatch = target?.channel == "another-page"
            if mismatch {
                #expect(try await !outbox.reserve(opening, channel: page.channelID, mode: .draft, at: 10))
            }
            let report = try await office()
            #expect(report.drafted == (mismatch ? 0 : 1))
            #expect(report.deferred == (mismatch ? 1 : 0))
            #expect(await page.submissions.isEmpty)
            #expect((try await office()).submitted == 0)
        }
    }

    @Test func revertingToDraftRevokesPublicDelivery() async throws {
        let target = NoticeTarget(channel: "test-page", mode: .publish)
        try await withApp(configure: { try await prepare($0, target: target) }) { app async throws -> Void in
            let page = RecordingPage()
            var office = await page.office(app, at: 10)
            #expect((try await office()).drafted == 1)
            office.mode = .publish
            #expect((try await office()).submitted == 0)
            let row = try #require(try await CommunicationRecord.find(opening.key, on: app.db))
            #expect(row.state == .drafted)
            #expect(row.deliveryMode == .draft)
            #expect(row.postID == nil)
        }
    }

    @Test(arguments: [true, false])
    func inaccessibleSiteDefersAndSubmissionIsNeverRepeated(ambiguous: Bool) async throws {
        let target = NoticeTarget(channel: "test-page", mode: .publish)
        try await withApp(configure: { try await prepare($0, target: target) }) { app async throws -> Void in
            let page = RecordingPage()
            var office = await page.office(app, at: 10)
            office.mode = .publish
            office.verifyRecord = { _, _ in throw CommunicationError.inaccessibleRecord }
            #expect((try await office()).deferred == 1)
            #expect(await page.submissions.isEmpty)
            #expect(await page.drafts.isEmpty)
            office.verifyRecord = { origin, event in
                #expect(origin.value + event.path == "https://ministry.example.org/consultations/42")
            }
            office.now = { 309 }
            #expect((try await office()).submitted == 0)
            office.now = { 310 }
            await page.simulateFailure(write: ambiguous)
            let report = try await office()
            #expect(report.submitted == (ambiguous ? 0 : 1))
            #expect(report.unconfirmed == (ambiguous ? opening : nil))
            #expect((try await office()).submitted == 0)
            #expect(await page.submissions.count == 1)
            #expect(await page.submissions.first?.hasSuffix("https://ministry.example.org/consultations/42") == true)
            let row = try #require(try await CommunicationRecord.find(opening.key, on: app.db))
            #expect(row.state == (ambiguous ? .reserved : .submitted))
            #expect(row.postID == (ambiguous ? nil : "post-1"))
            #expect(row.draftID == nil)
        }
    }
}
