import Fluent
import Foundation
import Testing
import VaporTesting
@testable import UselessAffairs

extension Decree {
    static func gazetteRuling(_ id: Int) throws -> Decree {
        let json = """
        {"day":\(id),"issuedAt":3600,"outcome":"ruling","decision":"Clock \(id) shall rest.",
         "reason":"The hands need a break.","sources":[]}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try decoder.decode(Decree.self, from: Data(json.utf8))
    }
}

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

    func office(_ app: Application, at time: TimeInterval,
                schedule: GazetteSchedule = .daily) -> PrepareCommunications {
        PrepareCommunications(
            outbox: FluentCommunicationOutbox(database: app.db, schedule: schedule), destination: self,
            register: FluentPublishedDecreeReader(database: app.db),
            origin: PublicOrigin("https://ministry.example.org"), now: { time }
        )
    }
}

struct CommunicationTests {
    private let morning = 8.0 * 3600
    private let selected = PressEvent.decree(publicationID: 1)
    private let expectedNotice = """
        May clock 1 take a day off?

        OFFICIAL GAZETTE · MUA-DEC-1

        Clock 1 shall rest.

        The Ministry’s autonomous AI agent conducted the inquiry, wrote the decree and selected it for the Gazette.

        Ministry of Useless Affairs
        Solving problems nobody has.
        """

    private func pending(_ event: PressEvent, until deadline: TimeInterval, target: NoticeTarget? = nil,
                         on db: any Database) async throws {
        let row = CommunicationRecord()
        row.id = event.key
        row.event = event
        row.channel = target?.channel
        row.deliveryMode = target?.mode
        row.expiresAt = deadline
        row.nextCheck = 0
        row.failedChecks = 0
        row.state = .pending
        try await row.create(on: db)
    }

    private func prepare(_ app: Application) async throws {
        try await prepare(app, target: nil)
    }

    private func prepare(_ app: Application, target: NoticeTarget?) async throws {
        try await configureDatabase(app)
        try await app.autoMigrate()
        let row = PublishedDecreeRecord()
        row.reference = PublishedDecree.reference(for: 1)
        row.title = "May clock 1 take a day off?"
        row.content = try Decree.gazetteRuling(1)
        try await row.create(on: app.db)
        let edition = GazetteRecord()
        edition.id = Int(morning)
        edition.completed = true
        edition.publicationID = try row.requireID()
        try await edition.create(on: app.db)
        try await pending(selected, until: morning + 3_600, target: target, on: app.db)
    }

    @Test func draftCreditsTheAgentAndInvitesReadersToExploreTheRegister() async throws {
        try await withApp(configure: prepare) { app async throws -> Void in
            let page = RecordingPage()
            let office = await page.office(app, at: morning + 10)
            #expect((try await office()).drafted == 1)
            let text = try #require(await page.drafts.first)
            #expect(text == """
                \(expectedNotice)

                Read the full decree and discover more problems no one asked us to solve.
                https://ministry.example.org/decrees/1
                """)
            let record = try #require(try await CommunicationRecord.find(selected.key, on: app.db))
            #expect(record.state == .drafted)
            #expect(record.channel == page.channelID)
            #expect(record.draftID == "draft-1")
            #expect((try await office()).drafted == 0)
            #expect(await page.reads == 1)
        }
    }

    @Test func draftWithoutPublicOriginKeepsTheAttributionAndOmitsTheInvitation() throws {
        let entry = PublishedDecree(
            publicationID: 1, reference: PublishedDecree.reference(for: 1),
            title: "May clock 1 take a day off?", content: try Decree.gazetteRuling(1)
        )
        #expect(PressNotice.decree(entry, origin: nil) == expectedNotice)
    }

    @Test func unselectedNoticesCannotBypassTheGazette() async throws {
        try await withApp(configure: prepare) { app async throws -> Void in
            let outbox = FluentCommunicationOutbox(database: app.db)
            let target = NoticeTarget(channel: "test-page", mode: .publish)
            for event in [PressEvent.opening(day: 42), .decree(publicationID: 2)] {
                try await pending(event, until: morning + 600, target: target, on: app.db)
                #expect(try await !outbox.reserve(event, channel: target.channel, mode: .publish, at: morning + 10))
            }
            #expect(try await outbox.pending(at: morning + 10)?.event == selected)
            #expect(try await outbox.reserve(selected, channel: target.channel, mode: .draft, at: morning + 10))
            #expect(try await outbox.pending(at: morning + 11) == nil)
        }
    }

    @Test func closedNoticesExpireWithoutContactingBuffer() async throws {
        try await withApp(configure: prepare) { app async throws -> Void in
            let page = RecordingPage()
            let office = await page.office(app, at: morning + 3_600)
            #expect((try await office()).drafted == 0)
            #expect(await page.reads == 0)
            #expect(try await CommunicationRecord.find(selected.key, on: app.db)?.state == .expired)
        }
    }

    @Test func readFailuresCanRecoverButAmbiguousWritesAreNeverReplayed() async throws {
        try await withApp(configure: prepare) { app async throws -> Void in
            let page = RecordingPage()
            let office = await page.office(app, at: morning + 10)
            await page.simulateFailure(read: true)
            await #expect(throws: CommunicationError.invalidChannel) { try await office() }
            #expect(try await CommunicationRecord.find(selected.key, on: app.db)?.state == .pending)
            await page.simulateFailure(write: true)
            let waiting = await page.office(app, at: morning + 309)
            #expect((try await waiting()).drafted == 0)
            #expect(await page.reads == 1)
            let retry = await page.office(app, at: morning + 310)
            #expect((try await retry()).unconfirmed == selected)
            #expect(try await CommunicationRecord.find(selected.key, on: app.db)?.state == .reserved)
            await page.simulateFailure()
            let restart = await page.office(app, at: morning + 311)
            #expect((try await restart()).drafted == 0)
            #expect(await page.drafts.count == 1)
        }
    }

    @Test func staleWakeRespectsANewerDeferralAndTheClosingTime() async throws {
        try await withApp(configure: prepare) { app async throws -> Void in
            let outbox = FluentCommunicationOutbox(database: app.db)
            let notice = try #require(try await outbox.pending(at: morning + 10))
            #expect(notice.event == selected)
            try await outbox.deferVerification(of: notice.event, at: morning + 11)
            #expect(try await !outbox.reserve(selected, channel: "page", mode: .draft, at: morning + 12))
            #expect(try await outbox.pending(at: morning + 311) == notice)
            try await outbox.deferVerification(of: notice.event, at: morning + 311)
            #expect(try await outbox.pending(at: morning + 2_110) == nil)
            #expect(try await outbox.pending(at: morning + 2_111) == notice)
            #expect(try await !outbox.reserve(selected, channel: "page", mode: .draft, at: morning + 3_600))
        }
    }

    @Test func overlappingWakesCannotCreateDuplicateDrafts() async throws {
        try await withApp(configure: prepare) { app async throws -> Void in
            let page = RecordingPage()
            let office = await page.office(app, at: morning + 10)
            async let first = office()
            async let second = office()
            let results = try await [first, second]
            #expect(results.map(\.drafted).reduce(0, +) == 1)
            #expect(await page.drafts.count == 1)
        }
    }

    @Test func failedTransactionsLeaveNoAnnouncement() async throws {
        try await withApp(configure: prepare) { app async throws -> Void in
            let event = PressEvent.decree(publicationID: 2)
            await #expect(throws: CommunicationError.invalidReservation) {
                try await sqliteTransaction(on: app.db) { db in
                    try await FluentCommunicationOutbox.nominate(
                        publicationID: 2, issuedAt: Date(timeIntervalSince1970: 100),
                        target: .init(channel: "test-page", mode: .draft), on: db
                    )
                    throw CommunicationError.invalidReservation
                }
            }
            #expect(try await CommunicationRecord.find(event.key, on: app.db) == nil)
        }
    }

    @Test func upgradePreservesDraftReceiptsAndNeverAuthorizesPendingEvents() async throws {
        try await withApp(configure: prepare) { app async throws -> Void in
            let page = RecordingPage()
            let office = await page.office(app, at: morning + 10)
            #expect((try await office()).drafted == 1)
            let decree = PressEvent.decree(publicationID: 2)
            try await pending(decree, until: morning + 600, on: app.db)
            // Keep both schema changes on one SQLite connection. Another pooled
            // connection can still have the pre-rollback schema cached at prepare time.
            try await app.db.withConnection { db in
                let migration = AddCommunicationDelivery()
                try await migration.revert(on: db)
                let legacy = try await CommunicationRecord.query(on: db)
                    .field(\.$draftID).filter(\.$id == selected.key).first()
                #expect(legacy?.draftID == "draft-1")
                try await migration.prepare(on: db)
            }
            let row = try #require(try await CommunicationRecord.find(selected.key, on: app.db))
            #expect(row.state == .drafted)
            #expect(row.draftID == "draft-1")
            let pending = try await FluentCommunicationOutbox(database: app.db).pending(at: morning + 20)
            #expect(pending == nil)
            let legacy = try #require(try await CommunicationRecord.find(decree.key, on: app.db))
            #expect(legacy.notice.target == nil)
        }
    }

    @Test func switchingToTheGazetteRetiresOnlyUndeliveredLegacyNotices() async throws {
        try await withApp(configure: prepare) { app async throws -> Void in
            let outbox = FluentCommunicationOutbox(database: app.db)
            try #require(try await outbox.reserve(selected, channel: "test-page", mode: .draft, at: morning + 1))
            let decree = PressEvent.decree(publicationID: 2)
            try await pending(decree, until: morning + 600, on: app.db)
            try await app.db.withConnection { db in
                let migration = CreateGazetteEditions()
                try await migration.revert(on: db)
                try await migration.prepare(on: db)
            }
            #expect(try await CommunicationRecord.find(selected.key, on: app.db)?.state == .reserved)
            #expect(try await CommunicationRecord.find(decree.key, on: app.db)?.state == .expired)
            #expect(try await outbox.pending(at: morning + 2) == nil)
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
            var office = await page.office(app, at: morning + 10)
            office.mode = .publish
            office.verifyRecord = { _, _ in Issue.record("Unexpected public check") }
            let outbox = FluentCommunicationOutbox(database: app.db)
            #expect(try await !outbox.reserve(selected, channel: page.channelID, mode: .publish, at: morning + 10))
            let mismatch = target?.channel == "another-page"
            if mismatch {
                #expect(try await !outbox.reserve(selected, channel: page.channelID, mode: .draft, at: morning + 10))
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
            var office = await page.office(app, at: morning + 10)
            #expect((try await office()).drafted == 1)
            office.mode = .publish
            #expect((try await office()).submitted == 0)
            let row = try #require(try await CommunicationRecord.find(selected.key, on: app.db))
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
            var office = await page.office(app, at: morning + 10)
            office.mode = .publish
            office.verifyRecord = { _, _ in throw CommunicationError.inaccessibleRecord }
            #expect((try await office()).deferred == 1)
            #expect(await page.submissions.isEmpty)
            #expect(await page.drafts.isEmpty)
            office.verifyRecord = { origin, event in
                #expect(origin.value + event.path == "https://ministry.example.org/decrees/1")
            }
            office.now = { morning + 309 }
            #expect((try await office()).submitted == 0)
            office.now = { morning + 310 }
            await page.simulateFailure(write: ambiguous)
            let report = try await office()
            #expect(report.submitted == (ambiguous ? 0 : 1))
            #expect(report.unconfirmed == (ambiguous ? selected : nil))
            #expect((try await office()).submitted == 0)
            #expect(await page.submissions.count == 1)
            #expect(await page.submissions.first?.hasSuffix("https://ministry.example.org/decrees/1") == true)
            let row = try #require(try await CommunicationRecord.find(selected.key, on: app.db))
            #expect(row.state == (ambiguous ? .reserved : .submitted))
            #expect(row.postID == (ambiguous ? nil : "post-1"))
            #expect(row.draftID == nil)
        }
    }
}
