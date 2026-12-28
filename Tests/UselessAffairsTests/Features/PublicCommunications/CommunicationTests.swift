import Fluent
import Foundation
import Testing
import VaporTesting
@testable import UselessAffairs

actor RecordingPage: DraftDestination {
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

    func saveDraft(_ text: String) throws -> String {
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
        try await FluentCommunicationOutbox.enqueue(opening, until: 3_600, on: app.db)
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
            #expect(batch == [opening])
            try await outbox.deferVerification(of: batch, at: 11)
            #expect(try await !outbox.reserve(opening, channel: "page", at: 12))
            #expect(try await outbox.pending(at: 311) == batch)
            try await outbox.deferVerification(of: batch, at: 311)
            #expect(try await outbox.pending(at: 2_110).isEmpty)
            #expect(try await outbox.pending(at: 2_111) == batch)
            #expect(try await !outbox.reserve(opening, channel: "page", at: 3_600))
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
}
