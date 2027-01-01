import AsyncHTTPClient
import Fluent
import Foundation
import NIOCore
import Testing
import VaporTesting
@testable import UselessAffairs

struct ParliamentTests {
    private let hour = Double(20_000 * 86_400 + 3600)
    private var day: Int { Sitting(at: hour).id }
    private let question = "Does a person waiting alone constitute a queue?"
    private let positions = Debate(
        thesis: "The first arrival acquires priority before a second person appears.",
        antithesis: "A person cannot be ahead of anyone until someone else arrives."
    )
    private let cast = ParliamentaryCast(motion: .whitmore, opposition: .holloway, speaker: .pritchard)
    private let lines = [
        "I move that the first person be recognised as a queue of one.",
        "I oppose a queue of one. Behind whom, precisely, is the honourable person waiting?",
        "Behind the person who has yet to arrive, as a courtesy.",
        "Then the latecomer would be first. This rewards lateness.",
        "If the latecomer would be first, we cannot begin until the last member arrives. The House stands adjourned."
    ]

    private func prepare(_ app: Application) async throws {
        // Install the reader explicitly in clock-controlled tests.
        try await configure(app, policy: ConsultationPolicy())
        try await app.autoMigrate()
        try await seedBallot(app, at: hour)
    }

    private func prepareSession(_ app: Application, at start: TimeInterval? = nil) async throws {
        try await configure(app, policy: ConsultationPolicy(schedule: .sessions))
        try await app.autoMigrate()
        try await seedBallot(app, at: start ?? hour)
    }

    private func seedBallot(_ app: Application, at closes: TimeInterval) async throws {
        let day = Sitting(at: closes).id
        let row = ConsultationRecord()
        row.id = day
        let options = [question, "Must a teaspoon stir?", "Can a clock be early?"]
        row.poll = try Consultation(day: day, options: options.enumerated().map { .init(id: $0, question: $1) },
                                    now: closes - 300, duration: 300)
        row.signingKey = Data(repeating: 1, count: 32)
        try await row.create(on: app.db)
        try await ConsultationSchedule.enqueue(row.poll, on: app.db)
        try await updateBudget(on: app.db, timestamp: closes, .editorialCall(day: day))
    }

    private func prepareWithBriefs(_ app: Application) async throws {
        try await prepare(app)
        try await addEvidence(to: app, receipts: false)
    }

    private struct Writer: DebateWriter {
        let lines: [String]
        func speak(_ brief: ParliamentaryBrief) throws -> String {
            guard lines.indices.contains(brief.turn.rawValue) else { throw DebateError.invalidTranscript }
            return lines[brief.turn.rawValue]
        }
    }

    @Test func oneVoicePerMemberAcrossAllDraws() throws {
        let members = Parliamentarian.allCases
        let expected: [Parliamentarian: String] = [
            .whitmore: "bm_daniel", .pritchard: "bf_emma", .pennington: "bm_george",
            .holloway: "bf_alice", .blackwell: "bm_lewis", .ashford: "bf_isabella",
            .fairchild: "bm_fable", .langley: "bf_lily", .finch: "am_michael", .beckett: "af_sarah"
        ]
        #expect(Set(expected.keys) == Set(members))
        #expect(Set(expected.values).count == members.count)
        for motion in members {
            for opposition in members where motion != opposition {
                for speaker in members where speaker != motion && speaker != opposition {
                    let cast = ParliamentaryCast(motion: motion, opposition: opposition, speaker: speaker)
                    let script = KokoroScript(try ParliamentaryDebate(cast: cast, lines: lines))
                    let order = [motion, opposition, motion, opposition, speaker]
                    #expect(script.speeches.map(\.voice) == order.compactMap { expected[$0] })
                    #expect(script.speeches.map(\.text) == lines)
                }
            }
        }
    }

    private struct SampleRenderer: SpeechRenderer {
        var invalid = false
        func render(_ job: VoiceJob) throws -> RenderedSpeech {
            let receipt = VoiceReceipt(frames: invalid ? [] : [24000, 48000, 24000, 96000, 48000],
                                       cpuMilliseconds: 77_040, bytes: 3)
            return RenderedSpeech(audio: Data([1, 2, 3]), receipt: receipt)
        }
    }

    private func withRecording(_ test: (Application, FluentRecordingOffice) async throws -> Void) async throws {
        try await withApp(configure: prepareWithBriefs) { app in
            let worker = ConveneParliament(clerk: FluentParliament(database: app.db),
                                          writer: Writer(lines: lines), now: { hour })
            #expect(try await worker.run())
            try await test(app, FluentRecordingOffice(database: app.db))
        }
    }

    private static let discovery = """
    {"match":"connected","connector":{"provider":"tigris","gateway_base_url":"http://sprite.internal/v1/gateway/tigris/test"}}
    """

    private func archive(status: Int = 200) throws -> TigrisArchive {
        let transport = SpriteTransport { request, timeout in
            #expect(request.url.hasPrefix("http://sprite.internal/v1/gateway/tigris/test/test-voices/parliament/\(day)/"))
            #expect(request.method == .PUT && timeout == .seconds(15))
            #expect(request.headers.first(name: "Content-Type") == "audio/mpeg")
            #expect(request.headers.first(name: "Authorization") == nil)
            return (status, Data())
        }
        return try TigrisArchive(bucket: "test-voices", discovery: Self.discovery, transport: transport)
    }

    @Test func lateRecordingUpdatesOnlyTheReleasedReplayAndItsPostedCost() async throws {
        try await withRecording { app, _ in
            let clerk = FluentParliament(database: app.db)
            let office = FluentRecordingOffice(database: app.db, narrationBucket: "test-voices")
            let broadcast = try #require(try await clerk.broadcast(for: day))
            let release = try #require(broadcast.clock.releases.last)
            for (name, time) in [("early", release - 0.1), ("public", hour + 380), ("archive", hour + 2_000)] {
                try app.grouped(PathComponent.constant(name)).register(collection: ParliamentViewController(
                    reader: clerk, treasury: FluentTreasury(database: app.db), hasPlayer: true,
                    recordings: office, now: { time }
                ))
            }
            let client = try app.testing()
            let path = "/parliament/\(day)"
            let update = "/public" + path + "/recording"
            #expect(try await client.sendRequest(.GET, "/early" + path + "/recording").status == .notFound)
            #expect(try await client.sendRequest(.POST, update).status == .notFound)
            let waiting = try await client.sendRequest(.GET, update)
            #expect(waiting.headers.first(name: .cacheControl) == "no-store")
            #expect(waiting.body.string.contains(#""pending":true"#))
            #expect(!waiting.body.string.contains("recording") && !waiting.body.string.contains("PRIVATE"))
            let screen = try await client.sendRequest(.GET, "/public" + path + "/gallery")
            #expect(screen.body.string.contains("data-audio-pending"))
            #expect(!screen.body.string.contains("data-gallery-wait") && screen.body.string.contains("player.js"))
            #expect(screen.body.string.contains(#"id="enter" hidden"#))
            #expect(screen.body.string.contains(#"id="voice-wait" hidden"#))
            #expect(screen.body.string.contains("Read the written record"))
            let csp = try #require(screen.headers.first(name: "Content-Security-Policy"))
            #expect(csp.contains("connect-src 'self' https://test-voices.t3.tigrisfiles.io"))
            let minutes = try await client.sendRequest(.GET, "/public" + path + "/minutes").body.string
            #expect(minutes.contains("Adjourned") && minutes.contains("data-refresh=\"15\""))
            #expect(minutes.contains("M$ 5,000") && minutes.contains("house-audio"))
            #expect(minutes.contains("after 90 seconds"))
            let record = try await client.sendRequest(.GET, "/public" + path).body.string
            #expect(record.contains("/assets/parliament/minutes.js"))
            #expect(try await RecordingRecord.query(on: app.db).count() == 0)
            let expired = try await client.sendRequest(.GET, "/archive" + path + "/gallery").body.string
            #expect(!expired.contains("data-audio-pending"))

            let recorder = RecordParliament(office: office, renderer: SampleRenderer(),
                                             archive: try archive(), now: { hour + 380 })
            #expect(try await recorder.run())
            let result = try await client.sendRequest(.GET, update).body.string
            #expect(result.contains(#""pending":false"#) && result.contains("test-voices.t3.tigrisfiles.io"))
            #expect(result.contains("24000,48000,24000,96000,48000") && result.contains("M$ 5,078"))
            #expect(!result.contains("speaker") && !result.contains("token"))
            let final = try await client.sendRequest(.GET, "/public" + path + "/minutes").body.string
            #expect(!final.contains("data-refresh") && final.contains("M$ 5,078"))
            #expect(try await CivicChargeRecord.query(on: app.db).count() == 1)
        }
    }

    @Test func recordingOutageAllowsCaptionedAdmissionAndRetryingAnExistingPoll() async throws {
        struct OfflineRecordings: RecordingReader {
            func recording(day: Int, at time: TimeInterval) async throws -> RecordingStatus? {
                throw RecordingError.unavailable
            }
        }
        try await withRecording { app, _ in
            try app.register(collection: ParliamentViewController(
                reader: FluentParliament(database: app.db), treasury: FluentTreasury(database: app.db),
                hasPlayer: true, recordings: OfflineRecordings(), now: { hour + 380 }
            ))
            let client = try app.testing()
            let path = "/parliament/\(day)"
            let gallery = try await client.sendRequest(.GET, path + "/gallery")
            #expect(gallery.status == .ok && gallery.body.string.contains(lines[4]))
            #expect(!gallery.body.string.contains("data-audio-pending"))
            #expect(try await client.sendRequest(.GET, path + "/recording").status == .serviceUnavailable)
        }
    }

    @Test func anActiveLeaseOutlivesTheFinalRecordingWindow() {
        let last = hour + 1590
        #expect(RecordingSchedule.canStillDeliver(day: day, at: last, attempts: 0, claimedAt: nil))
        #expect(!RecordingSchedule.canStillDeliver(day: day, at: last + 1, attempts: 0, claimedAt: nil))
        #expect(RecordingSchedule.canStillDeliver(day: day, at: last + 1, attempts: 2, claimedAt: last))
        #expect(RecordingSchedule.canStillDeliver(day: day, at: last + VoiceJob.lease - 1, attempts: 2, claimedAt: last))
        #expect(!RecordingSchedule.canStillDeliver(day: day, at: last + VoiceJob.lease, attempts: 2, claimedAt: last))
        #expect(!RecordingSchedule.canStillDeliver(day: day, at: hour + 1200, attempts: 2, claimedAt: hour + 900))
        #expect(TigrisArchive.origin(bucket: "voices.example.com") == nil)
    }

    @Test func recordingCommitsOnceAndCannotBeReadAheadOrBilledTwice() async throws {
        try await withRecording { app, office in
            let treasury = FluentTreasury(database: app.db)
            let recorder = RecordParliament(office: office, renderer: SampleRenderer(),
                                             archive: try archive(), now: { hour + 380 })
            async let a = recorder.run()
            async let b = recorder.run()
            let winners = try await [a, b]
            #expect(winners.filter { $0 }.count == 1)
            let clerk = FluentParliament(database: app.db)
            let saved = try #require(try await clerk.broadcast(for: day))
            let release = try #require(saved.clock.releases.last)
            try app.register(collection: ParliamentViewController(reader: clerk, treasury: treasury,
                hasPlayer: true, recordings: office, now: { release }))
            let client = try app.testing()
            let path = "/parliament/\(day)"
            #expect(try await client.sendRequest(.GET, path + "/audio").status == .notFound)
            let gallery = try await client.sendRequest(.GET, path + "/gallery")
            let html = gallery.body.string
            #expect(html.contains("Cost of proceedings</dt><dd>M$ 5,078"))
            #expect(html.contains("data-recording=\"https://test-voices.t3.tigrisfiles.io/parliament/\(day)/"))
            #expect(html.contains("data-frames=\"24000,48000,24000,96000,48000\""))
            #expect(!html.contains("sprite.internal"))
            let csp = try #require(gallery.headers.first(name: "Content-Security-Policy"))
            #expect(csp.contains("connect-src 'self' https://test-voices.t3.tigrisfiles.io"))
            let id = Investigation.id(forConsultation: day)
            let expense = CaseExpenditure(try await treasury.journal(for: id))
            #expect(expense.total == 6_078 && expense.parliament == 5_078)
            #expect(expense.ministerialDeliberations == 1_000 && expense.narration == 78)
            let month = try await treasury.expenditure(in: BudgetPeriod(Date(timeIntervalSince1970: hour)))
            #expect(month.narration == ServiceTotal(units: 78, amount: 78))
            #expect(month.research == 6_000 && month.administration == 78 && month.total == expense.total)
            #expect(try await ResearchBudgetRecord.query(on: app.db).first()?.ledger.modelCallsToday == 6)
            let row = try #require(try await RecordingRecord.find(day, on: app.db))
            row.publicURL = "https://example.org/another.mp3"
            try await row.update(on: app.db)
            let fallback = try await client.sendRequest(.GET, path + "/gallery")
            #expect(fallback.status == .ok && !fallback.body.string.contains("data-recording"))
            #expect(try await recorder.run() == false)
        }
    }

    @Test func voiceFailureLeavesTextAndBudgetIntactWithOneBoundedRetry() async throws {
        try await withRecording { (app, office) async throws in
            let storage = try archive(status: 403)
            let renderer = SampleRenderer(invalid: true)
            let late = RecordParliament(office: office, renderer: renderer, archive: storage, now: { hour + 180 })
            #expect(try await late.run() == false)
            #expect(try await RecordingRecord.find(day, on: app.db) == nil)
            let first = RecordParliament(office: office, renderer: renderer, archive: storage, now: { hour + 300 })
            await #expect(throws: RecordingError.invalidReceipt) { try await first.run() }
            #expect(try await first.run() == false)
            let second = RecordParliament(office: office, renderer: SampleRenderer(), archive: storage, now: { hour + 900 })
            await #expect(throws: ConnectorError.gatewayStatus(403)) { try await second.run() }
            let journal = try await RecordingAttemptRecord.query(on: app.db).sort(\.$id).all()
            #expect(journal.map(\.outcome) == ["synthesis.invalidReceipt", "upload.http_403"])
            let next = try #require(RecordingSchedule(at: hour + 1200))
            #expect(try await office.claim(next) == nil)
            #expect(try await office.recording(day: day, at: hour + 1200) == nil)
            #expect(try await FluentParliament(database: app.db).hasReplay(for: day, at: hour + 1200))
            #expect(try await CivicChargeRecord.query(on: app.db).count() == 0)
        }
    }

    @Test func earlyAudioCannotReachThePublicBucketUntilTheSpeakerIsReleased() async throws {
        try await withRecording { (app, office) async throws in
            let transport = SpriteTransport { _, _ in
                Issue.record("Unreleased speeches reached the connector")
                return (200, Data())
            }
            let storage = try TigrisArchive(bucket: "test-voices", discovery: Self.discovery, transport: transport)
            let recorder = RecordParliament(office: office, renderer: SampleRenderer(), archive: storage,
                                             now: { hour + 300 }, wait: { delay in #expect(delay > .zero) })
            await #expect(throws: RecordingError.notReleased) { try await recorder.run() }
            #expect(try await CivicChargeRecord.query(on: app.db).count() == 0)
        }
    }

    @Test func suspendedWorkerCannotUploadAnExpiredClaimOrChargeItsReplacement() async throws {
        final class Clock: @unchecked Sendable {
            private let lock = NSLock()
            private var elapsed = 0.0
            func suspend() { lock.withLock { elapsed += VoiceJob.lease } }
            func read() -> TimeInterval { lock.withLock { elapsed } }
        }
        try await withRecording { (app, office) async throws in
            let clock = Clock()
            let transport = SpriteTransport { _, _ in
                Issue.record("Expired recording reached the connector")
                return (200, Data())
            }
            let storage = try TigrisArchive(bucket: "test-voices", discovery: Self.discovery, transport: transport)
            let recorder = RecordParliament(office: office, renderer: SampleRenderer(), archive: storage,
                                            now: { hour + 300 + clock.read() }, wait: { _ in clock.suspend() })
            await #expect(throws: RecordingError.staleClaim) { try await recorder.run() }
            #expect(try await CivicChargeRecord.query(on: app.db).count() == 0)
            let retry = RecordParliament(office: office, renderer: SampleRenderer(),
                                         archive: try archive(), now: { hour + 600 })
            #expect(try await retry.run())
            #expect(try await CivicChargeRecord.query(on: app.db).count() == 1)
        }
    }

    @Test func storageRejectsWrongConnectorsAndUnsafeDestinations() throws {
        let transport = SpriteTransport { _, _ in (200, Data()) }
        for name in ["../test", "a.b", "a?acl", "mixedCase", "-bucket"] {
            #expect(throws: ConnectorError.self) {
                try TigrisArchive(bucket: name, discovery: Self.discovery, transport: transport)
            }
        }
        for replacement in ["https://example.org/", "http://sprite.internal/v1/gateway/tavily/"] {
            let bad = Self.discovery.replacingOccurrences(of: "http://sprite.internal/v1/gateway/tigris/", with: replacement)
            #expect(throws: ConnectorError.self) {
                try TigrisArchive(bucket: "test-voices", discovery: bad, transport: transport)
            }
        }
    }

    @Test func dailyScheduleDoesNotExposeParliament() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            #expect(!app.routes.all.contains { $0.path.description.contains("parliament") })
            #expect(try await app.testing().sendRequest(.GET, "/parliament/\(day)").status == .notFound)
        }
    }

    @Test func missingParliamentaryArchiveDoesNotInterruptOfficialPages() async throws {
        try await withApp(configure: { app in
            try await prepareSession(app)
            // Simulate an unavailable archive on this test's in-memory database.
            try await CreateParliamentaryBroadcasts().revert(on: app.db)
        }) { app in
            let client = try app.testing()
            for path in ["/consultations", "/consultations/\(day)", "/consultations/\(day)/progress"] {
                let response = try await client.sendRequest(.GET, path)
                #expect(response.status == .ok)
                #expect(response.body.string.contains("data-case-day=\"\(day)\""))
                #expect(!response.body.string.contains("href=\"/parliament/"))
            }
        }
    }

    @Test func concurrentWakesProduceOneDebateAndOneChargePerSpeech() async throws {
        try await withApp(configure: prepareWithBriefs) { app in
            let clerk = FluentParliament(database: app.db)
            let worker = ConveneParliament(clerk: clerk, writer: Writer(lines: lines), now: { hour })
            async let left = worker.run()
            async let right = worker.run()
            let results = try await [left, right]
            #expect(results.filter { $0 }.count == 1)
            let saved = try #require(try await clerk.broadcast(for: day))
            #expect(saved.matter.question == question)
            #expect(saved.debate.lines == lines)
            #expect(try await ResearchBudgetRecord.query(on: app.db).first()?.ledger.modelCallsToday == 6)
            let entries = try await TreasuryEntryRecord.query(on: app.db).filter(\.$phase == .parliament).all()
            #expect(entries.count == 5 && entries.allSatisfy { $0.investigationID == Investigation.id(forConsultation: day) })
            let treasury = FluentTreasury(database: app.db)
            let id = Investigation.id(forConsultation: day)
            let cost = CaseExpenditure(try await treasury.journal(for: id))
            #expect(cost.parliament == 5_000)
            #expect(cost.ministerialDeliberations == 1_000)
            #expect(cost.total == 6_000)
            #expect(try await treasury.expenditures(for: [id])[id] == cost)
            #expect(try await ConsultationSchedule.find(day, on: app.db)?.nextAttempt == hour)
            let file = try #require(try await InvestigationRecord.find(Investigation.id(forConsultation: day), on: app.db))
            #expect(file.progress.preparedDebate?.arguments == positions && file.leaseToken == "PRIVATE-lease")
        }
    }

    @Test(arguments: [1, 2, 3])
    func vacantQuartersHostOneOrdinaryDebateWithoutAVisitor(_ quarter: Int) async throws {
        let start = hour + Double(quarter) * Sitting.seconds
        let slot = Sitting(at: start)
        #expect(slot.procedure != .ordinary)
        try await withApp(configure: { app in
            try await prepareSession(app, at: start)
        }) { app in
            let clerk = FluentParliament(database: app.db, draw: { cast })
            let firstWake = ConveneParliament(clerk: clerk, writer: Writer(lines: []), now: { start })
            #expect(try await firstWake.run() == false)
            #expect(try await clerk.galleryAccess(for: slot.id, at: start) == .scheduled(opensAt: start + 285))
            #expect(try await clerk.galleryAccess(for: slot.id, at: start + 285) == .open)
            #expect(try await clerk.galleryAccess(for: slot.id, at: start + Sitting.seconds) == nil)
            guard case .waiting(let subject) = try await clerk.gallery(for: slot.id, at: start + 285) else {
                Issue.record("Expected a waiting room before the briefs arrive")
                return
            }
            #expect(subject == question)
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 1)

            try await addEvidence(to: app, at: start, receipts: false)
            let worker = ConveneParliament(clerk: clerk, writer: Writer(lines: lines), now: { start + 600 })
            #expect(try await worker.run())
            #expect(try await worker.run() == false)
            let saved = try #require(try await clerk.broadcast(for: slot.id))
            #expect(saved.debate.lines == lines)
            #expect(try await clerk.galleryAccess(for: slot.id, at: start + 900) == .adjourned)
            #expect(try await ResearchBudgetRecord.query(on: app.db).first()?.ledger.modelCallsToday == 6)
            #expect(try await TreasuryEntryRecord.query(on: app.db).filter(\.$phase == .parliament).count() == 5)
        }
    }

    @Test(arguments: [1, 2, 3])
    func calledHearingsExcludeParliamentEvenWithAStaleBallot(_ quarter: Int) async throws {
        let start = hour + Double(quarter) * Sitting.seconds
        let slot = Sitting(at: start)
        try await withApp(configure: { app in
            try await prepareSession(app, at: start)
            try await addEvidence(to: app, at: start, receipts: false)
        }) { app in
            let hearing = AppointmentRecord()
            hearing.id = UUID()
            hearing.publicationID = 1
            hearing.procedure = slot.procedure
            hearing.queue = try #require(slot.procedure.queue)
            hearing.bookedFor = slot.id - 4
            hearing.calledIn = slot.id
            try await hearing.create(on: app.db)

            let clerk = FluentParliament(database: app.db)
            let worker = ConveneParliament(clerk: clerk, writer: Writer(lines: []), now: { start + 300 })
            #expect(try await worker.run() == false)
            #expect(try await clerk.galleryAccess(for: slot.id, at: start) == nil)
            #expect(try await clerk.galleryAccess(for: slot.id, at: start + 285) == nil)
            guard case .unavailable = try await clerk.gallery(for: slot.id, at: start + 285) else {
                Issue.record("An occupied seat must have no waiting room")
                return
            }
            #expect(try await ParliamentaryRecord.query(on: app.db).count() == 0)
            #expect(try await ResearchBudgetRecord.query(on: app.db).first()?.ledger.modelCallsToday == 1)
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 1)
        }
    }

    @Test func midnightDoesNotAdvertiseAnUnfundedDebateOrPollTheWaitingRoom() async throws {
        let midnight = hour - 3600
        let slot = Sitting(at: midnight)
        try await withApp(configure: { app in
            try await configure(app, policy: ConsultationPolicy())
            try await app.autoMigrate()
            try await seedBallot(app, at: midnight)
        }) { app in
            let clerk = FluentParliament(database: app.db)
            #expect(try await clerk.galleryAccess(for: slot.id, at: midnight) == .closed(.funds))
            let time = midnight + 285
            let routes = app.grouped("test")
            try routes.register(collection: ConsultationViewController(
                reader: FluentConsultations(database: app.db), cases: FluentConsultationCaseReader(database: app.db),
                secure: false, replays: ReplayLinks(reader: clerk), galleryAccess: clerk.galleryAccess, now: { time }
            ))
            try routes.register(collection: ParliamentViewController(
                reader: clerk, treasury: FluentTreasury(database: app.db), hasPlayer: true, now: { time }
            ))
            let client = try app.testing()
            let card = try await client.sendRequest(.GET, "/test/consultations/\(slot.id)/progress").body.string
            #expect(card.contains(GalleryClosure.funds.notice) && !card.contains("href=\"/parliament/"))
            let minutes = try await client.sendRequest(.GET, "/test/parliament/\(slot.id)/minutes").body.string
            #expect(minutes.contains(GalleryClosure.funds.notice) && !minutes.contains("data-refresh"))
            let gallery = try await client.sendRequest(.GET, "/test/parliament/\(slot.id)/gallery")
            #expect(gallery.status == .ok && gallery.body.string.contains(GalleryClosure.funds.notice))
            #expect(!gallery.body.string.contains("<script") && !gallery.body.string.contains("sound-wave"))
            #expect(!gallery.body.string.contains("data-refresh") && !gallery.body.string.contains("id=\"enter\""))
            #expect(try await ParliamentaryRecord.query(on: app.db).count() == 0)
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 1)
        }
    }

    @Test func remainingTurnsAndAnOutstandingCallDetermineWhetherToKeepWaiting() async throws {
        try await withApp(configure: prepareWithBriefs) { app in
            let clerk = FluentParliament(database: app.db)
            #expect(try await clerk.galleryAccess(for: day, at: hour + 765) == .open)
            #expect(try await clerk.galleryAccess(for: day, at: hour + 766) == .closed(.time))
            guard case .closed(_, .time) = try await clerk.gallery(for: day, at: hour + 766) else {
                Issue.record("A new exchange no longer fits in the sitting")
                return
            }
            let first = try #require(try await clerk.reserve(day: day, at: hour + 765))
            #expect(try await clerk.galleryAccess(for: day, at: hour + 766) == .open)
            try await clerk.file(lines[0], for: first, at: hour + 767)
            #expect(try await clerk.galleryAccess(for: day, at: hour + 780) == .open)
            #expect(try await clerk.galleryAccess(for: day, at: hour + 781) == .closed(.time))
            _ = try #require(try await clerk.reserve(day: day, at: hour + 780))
            #expect(try await clerk.galleryAccess(for: day, at: hour + 831) == .closed(.interrupted))
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 3)
        }
    }

    @Test func respectsClosedBallotWindowAndProtectsTheCurrentQuarter() async throws {
        try await withApp(configure: prepareWithBriefs) { app in
            let clerk = FluentParliament(database: app.db)
            let ballot = try #require(try await ConsultationRecord.find(day, on: app.db))
            ballot.poll = try Consultation(day: day, options: ballot.poll.options, now: hour, duration: 60)
            try await ballot.update(on: app.db)
            #expect(try await clerk.reserve(day: day, at: hour) == nil)
            #expect(try await clerk.reserve(day: day, at: hour + 766) == nil)
            #expect(try await clerk.reserve(day: day, at: hour + 900) == nil)
            let account = try #require(try await ResearchBudgetRecord.query(on: app.db).first())
            let period = BudgetPeriod(Date(timeIntervalSince1970: hour))
            account.ledger.modelCallsToday += account.ledger.availableCalls(in: period) - 15
            try await account.update(on: app.db)
            #expect(try await clerk.reserve(day: day, at: hour + 60) == nil)
            #expect(try await ParliamentaryRecord.query(on: app.db).count() == 0)
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 1)
        }
    }

    @Test func lateBriefsStartOnlyAfterBothPositionsAreReady() async throws {
        try await withApp(configure: prepare) { app in
            let clerk = FluentParliament(database: app.db, draw: { cast })
            let worker = ConveneParliament(clerk: clerk, writer: Writer(lines: []), now: { hour + 600 })
            #expect(try await worker.run() == false)
            try await addEvidence(to: app, receipts: false)
            let file = try #require(try await InvestigationRecord.find(Investigation.id(forConsultation: day), on: app.db))
            let completed = file.progress
            file.progress = .pending
            try await file.update(on: app.db)
            #expect(try await worker.run() == false)
            let identical = Debate(thesis: positions.thesis, antithesis: positions.thesis)
            file.progress = InvestigationProgress(steps: [.debated(.init(arguments: identical))])
            try await file.update(on: app.db)
            #expect(try await worker.run() == false)
            #expect(try await ParliamentaryRecord.query(on: app.db).count() == 0)
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 1)

            file.progress = completed
            try await file.update(on: app.db)
            let call = try #require(try await clerk.reserve(day: day, at: hour + 660))
            #expect(call.brief.timeout == .seconds(36))
            #expect(call.brief.positionToDefend == positions.thesis)
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 2)
        }
    }

    @Test func waitingRoomClosesWithoutExposingAnUnfinishedTranscript() async throws {
        try await withApp(configure: prepareWithBriefs) { app in
            let clerk = FluentParliament(database: app.db)
            let first = try #require(try await clerk.reserve(day: day, at: hour))
            try await clerk.file(lines[0], for: first, at: hour + 1)
            #expect(try await !clerk.hasReplay(for: day, at: hour + 900))
            try app.register(collection: ParliamentViewController(
                reader: clerk, treasury: FluentTreasury(database: app.db), hasPlayer: true, now: { hour + 900 }))
            let client = try app.testing()
            for path in ["/parliament/\(day)", "/parliament/\(day)/minutes"] {
                let html = try await client.sendRequest(.GET, path).body.string
                #expect(html.contains("No parliamentary exchange"))
                #expect(!html.contains(lines[0]) && !html.contains("data-refresh") && !html.contains("minutes.js"))
            }
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 2)
        }
    }

    @Test func officialBusinessCanReclaimBudgetBetweenInterventions() async throws {
        try await withApp(configure: prepareWithBriefs) { app in
            let clerk = FluentParliament(database: app.db)
            let first = try #require(try await clerk.reserve(day: day, at: hour))
            try await clerk.file(lines[0], for: first, at: hour + 15)
            let account = try #require(try await ResearchBudgetRecord.query(on: app.db).first())
            let period = BudgetPeriod(Date(timeIntervalSince1970: hour))
            account.ledger.modelCallsToday += account.ledger.availableCalls(in: period) - 14
            try await account.update(on: app.db)
            #expect(try await clerk.reserve(day: day, at: hour + 20) == nil)
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 2)
            #expect(try await clerk.broadcast(for: day) == nil)
        }
    }

    @Test func aSuspendedCaseCannotStartADebate() async throws {
        try await withApp(configure: prepareWithBriefs) { app in
            let schedule = try #require(try await ConsultationSchedule.find(day, on: app.db))
            schedule.suspension = .allowance
            try await schedule.update(on: app.db)
            let clerk = FluentParliament(database: app.db)
            #expect(try await clerk.galleryAccess(for: day, at: hour) == nil)
            #expect(try await clerk.galleryAccess(for: day, at: hour + 300) == nil)
            #expect(try await clerk.reserve(day: day, at: hour) == nil)
            #expect(try await ParliamentaryRecord.query(on: app.db).count() == 0)
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 1)
        }
    }

    @Test func failedDebateDoesNotPreventTheOfficialCaseFromBeingHeardAndPublished() async throws {
        try await withApp(configure: prepare) { app in
            let row = TopicRecord()
            row.id = day
            var edition = TopicEdition(day: day)
            let poll = try #require(try await ConsultationRecord.find(day, on: app.db)?.poll)
            edition.topics = poll.options.map {
                Topic(question: $0.question, subject: "queue", domain: "test", method: "survey",
                      angle: "status", query: "queue definition")
            }
            edition.topics[0].debate = positions
            edition.shortlist = [0, 1, 2]
            edition.attempts = 1
            edition.checks[0] = SearchEvidence(retrievedAt: Date(timeIntervalSince1970: hour - 400),
                                               sources: [.init(url: "https://example.org/a", excerpt: "A queue.")])
            edition.decisions = [.init(id: 0, source: 1, reason: "Research lead")]
            row.edition = edition
            row.slate = edition.slate
            row.busyUntil = 0
            try await row.create(on: app.db)
            let queue = FluentWinningCaseQueue(database: app.db, now: { hour + 300 })
            let claim = try #require(try await queue.claimNext())
            let item = try #require(try await queue.prepare(claim))
            let file = try #require(try await InvestigationRecord.find(item.seed.id, on: app.db))
            let clerk = FluentParliament(database: app.db)
            let worker = ConveneParliament(clerk: clerk, writer: Writer(lines: []), now: { hour + 300 })
            await #expect(throws: DebateError.invalidTranscript) { try await worker.run() }
            #expect(try await worker.run() == false)
            #expect(try await clerk.broadcast(for: day) == nil)

            let ruling = WebFinding(summary: "One person suffices.", citations: [1],
                                    reason: "The first place is occupied.", position: .thesis)
            file.progress = InvestigationProgress(steps: item.initial.steps + [.cited(ruling)])
            try await file.update(on: app.db)
            try await queue.finish(item)
            #expect(try await PublishedDecreeRecord.query(on: app.db).count() == 0)
            try await FluentWinningCaseQueue(database: app.db, now: { hour + 900 }).finish(item)
            #expect(try await PublishedDecreeRecord.query(on: app.db).first()?.content?.decision == ruling.summary)
            #expect(try await ConsultationSchedule.find(day, on: app.db) == nil)
        }
    }

    @Test func admissionFallsBackToTheRecordWithoutThePlayer() {
        for access in [GalleryAccess.open, .live, .adjourned] {
            let card = CaseGalleryViewModel(access, day: day, hasPlayer: false)
            #expect(card.path == PublicRecordPath.parliament(day))
            #expect(card.label.contains("written record") || card.label == "Read the minutes")
        }
    }

    @Test func galleryDoorsOpenBeforeExaminationWithoutStartingTheDebate() async throws {
        try await withApp(configure: prepareWithBriefs) { app in
            let clerk = FluentParliament(database: app.db)
            let schedule = try #require(try await ConsultationSchedule.find(day, on: app.db))
            schedule.nextAttempt = hour + 300
            try await schedule.update(on: app.db)
            let opens = hour + 285
            let record = "/parliament/\(day)"
            let report = "/consultations/\(day)"
            // The same case is visible in the index, its report and the live fragment.
            for (name, time) in [("early", opens - 0.01), ("doors", opens), ("examination", hour + 300),
                                 ("live", hour + 600), ("replay", hour + 700)] {
                let routes = app.grouped(PathComponent.constant(name))
                try routes.register(collection: ConsultationViewController(
                    reader: FluentConsultations(database: app.db), cases: FluentConsultationCaseReader(database: app.db),
                    secure: false, replays: ReplayLinks(reader: clerk), galleryAccess: clerk.galleryAccess, now: { time }
                ))
                try routes.register(collection: ParliamentViewController(
                    reader: clerk, treasury: FluentTreasury(database: app.db), hasPlayer: true, now: { time }
                ))
            }
            let client = try app.testing()
            for path in ["/consultations", report, report + "/progress"] {
                let html = try await client.sendRequest(.GET, "/early" + path).body.string
                #expect(html.contains("Public gallery opens at 01:04:45 UTC"))
                #expect(html.contains("data-label=\"Public gallery opens in\""))
                #expect(html.contains("data-at=\"\(Int(opens))\""))
                #expect(!html.contains("Next review in") && !html.contains(record))
            }
            for suffix in ["", "/minutes", "/gallery", "/decision"] {
                #expect(try await client.sendRequest(.GET, "/early" + record + suffix).status == .notFound)
            }
            for name in ["doors", "examination"] {
                let button = try await client.sendRequest(.GET, "/\(name)" + report + "/progress").body.string
                #expect(button.contains("Enter the public gallery") && button.contains("href=\"\(record)/gallery\""))
                #expect(!button.contains("Public gallery opens") && !button.contains("<strong>Live</strong>"))
                let waiting = try await client.sendRequest(.GET, "/\(name)" + record).body.string
                #expect(waiting.contains("Awaiting the House"))
                let lobby = try await client.sendRequest(.GET, "/\(name)" + record + "/gallery")
                #expect(lobby.status == .ok && lobby.body.string.contains("data-gallery-wait"))
                #expect(lobby.body.string.contains("The House is convening."))
                #expect(lobby.body.string.contains("id=\"gallery-exit\" href=\"\(record)/decision\""))
                #expect(lobby.body.string.contains("Exit gallery") && lobby.body.string.contains("gallery-exit.js"))
            }
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 1)
            let worker = ConveneParliament(clerk: clerk, writer: Writer(lines: lines), now: { hour + 600 })
            #expect(try await worker.run())
            let saved = try #require(try await clerk.broadcast(for: day))
            let end = saved.clock.adjournedAt
            #expect(try await clerk.galleryAccess(for: day, at: hour + 599.99) == .open)
            #expect(try await clerk.galleryAccess(for: day, at: end - 0.01) == .live)
            #expect(try await clerk.galleryAccess(for: day, at: end) == .adjourned)
            let live = try await client.sendRequest(.GET, "/live" + report + "/progress").body.string
            #expect(live.contains("<strong>Live</strong>") && live.contains("Attend the sitting"))
            #expect(live.contains("href=\"\(record)/gallery\"") && !live.contains("Watch the replay"))
            let replay = try await client.sendRequest(.GET, "/replay" + report + "/progress").body.string
            #expect(replay.contains("Watch the replay") && replay.contains("href=\"\(record)/gallery\""))
            #expect(!replay.contains("<strong>Live</strong>"))
            for card in [live, replay] {
                #expect(!card.contains("PRIVATE") && !card.contains(lines[0]) && !card.contains(positions.thesis))
            }
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 6)
        }
    }

    @Test func earlyFilingCannotSkipTheWaitingRoom() async throws {
        try await withApp(configure: prepareWithBriefs) { app in
            let clerk = FluentParliament(database: app.db)
            let worker = ConveneParliament(clerk: clerk, writer: Writer(lines: lines), now: { hour })
            #expect(try await worker.run())
            let doors = hour + 285
            #expect(try await clerk.gallery(for: day, at: doors - 0.01) == nil)
            #expect(try await clerk.galleryAccess(for: day, at: doors - 0.01) == .scheduled(opensAt: doors))
            for time in [doors, hour + 299.99] {
                #expect(try await clerk.galleryAccess(for: day, at: time) == .open)
                #expect(try await !clerk.hasReplay(for: day, at: time))
                guard case .waiting = try await clerk.gallery(for: day, at: time) else {
                    Issue.record("An early filing must wait for the examination")
                    return
                }
            }
            #expect(try await clerk.galleryAccess(for: day, at: hour + 300) == .live)
            guard case .broadcasting(let broadcast) = try await clerk.gallery(for: day, at: hour + 300) else {
                Issue.record("The filed broadcast should start at examination")
                return
            }
            #expect(broadcast.clock.releases.first == hour + 300)
        }
    }

    @Test func incompleteReservationCannotBypassTheCardThroughADirectLink() async throws {
        try await withApp(configure: prepareWithBriefs) { app in
            let clerk = FluentParliament(database: app.db)
            let worker = ConveneParliament(clerk: clerk, writer: Writer(lines: lines), now: { hour + 300 })
            #expect(try await worker.run())
            // Simulate an inconsistent record with a filing time but no final reservation.
            let row = try #require(try await ParliamentaryRecord.find(day, on: app.db))
            row.reserved -= 1
            try await row.update(on: app.db)
            let time = hour + 600
            #expect(try await clerk.galleryAccess(for: day, at: time) == .open)
            #expect(try await !clerk.hasReplay(for: day, at: time))
            try app.register(collection: ParliamentViewController(
                reader: clerk, treasury: FluentTreasury(database: app.db), hasPlayer: true, now: { time }
            ))
            let client = try app.testing()
            for suffix in ["", "/minutes"] {
                let body = try await client.sendRequest(.GET, "/parliament/\(day)" + suffix).body.string
                #expect(body.contains("Awaiting the House") && !body.contains(lines[0]))
            }
            let lobby = try await client.sendRequest(.GET, "/parliament/\(day)/gallery")
            #expect(lobby.status == .ok && lobby.body.string.contains("data-gallery-wait"))
            #expect(!lobby.body.string.contains(lines[0]) && !lobby.body.string.contains("player.js"))
        }
    }

    @Test func visitorsShareTheSameClockAndCannotReadAheadOrSpendCredits() async throws {
        try await withApp(configure: prepare) { app in
            let clerk = FluentParliament(database: app.db)
            try app.register(collection: ParliamentViewController(
                reader: clerk, treasury: FluentTreasury(database: app.db), hasPlayer: true, now: { hour + 306 }))
            let client = try app.testing()
            let path = "/parliament/\(day)"
            for url in [path, path + "/minutes"] {
                let response = try await client.sendRequest(.GET, url)
                #expect(response.status == .ok)
                let html = response.body.string
                #expect(html.contains("Awaiting the House") && html.contains("data-refresh=\"15\""))
                #expect(!html.contains("house-live") && !html.contains(lines[0]))
            }
            let waiting = try await client.sendRequest(.GET, path + "/gallery")
            #expect(waiting.status == .ok && waiting.body.string.contains("data-gallery-wait"))
            #expect(waiting.body.string.contains("data-refresh=\"15\""))
            #expect(waiting.body.string.contains("Read the written record"))
            #expect(!waiting.body.string.contains("player.js") && !waiting.body.string.contains("data-motion"))
            #expect(try await client.sendRequest(.GET, "/parliament/\(day + 1)").status == .notFound)
            #expect(try await client.sendRequest(.POST, path).status == .notFound)
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 1)
            try await addEvidence(to: app)
            #expect(try await ParliamentaryRecord.query(on: app.db).count() == 0)
            let worker = ConveneParliament(clerk: clerk, writer: Writer(lines: lines), now: { hour + 300 })
            #expect(try await worker.run())
            for url in [path, path + "/minutes"] {
                let response = try await client.sendRequest(.GET, url)
                #expect(response.status == .ok)
                #expect(response.headers.first(name: .cacheControl) == "no-store")
                let body = response.body.string
                #expect(body.contains("data-refresh=\"6\""))
                #expect(body.contains(lines[1]) && !body.contains(lines[2]))
                #expect(body.contains("The Opposition"))
                #expect(!body.contains("house-replay") && !body.contains("player.js"))
                #expect(!body.contains(positions.thesis) && !body.contains(positions.antithesis))
                #expect(!body.contains("PRIVATE") && !body.contains("Awaiting the House"))
            }
            let live = try await client.sendRequest(.GET, path + "/gallery")
            let lobby = live.body.string
            #expect(live.status == .ok && lobby.contains("The House is in session."))
            #expect(lobby.contains("data-refresh=\"6\"") && lobby.contains("minutes.js"))
            #expect(lobby.contains(#"data-gallery-wait="2""#))
            #expect(lobby.contains("sound-wave") && !lobby.contains("player.js"))
            #expect(!lobby.contains("data-audio-pending") && !lobby.contains("data-recording"))
            #expect(!lobby.contains("PRIVATE") && !lobby.contains(positions.thesis))
            #expect(!lines.contains { lobby.contains($0) })
            #expect(live.headers.first(name: .cacheControl) == "no-store")
            #expect(live.headers.first(name: "X-Robots-Tag") == "noindex")
            #expect(try await ResearchBudgetRecord.query(on: app.db).first()?.ledger.modelCallsToday == 6)
        }
    }

    @Test func treasuryFailureDoesNotBlockAnAdjournedSittingOrImplyZeroCost() async throws {
        struct UnavailableLedger: CaseExpenditureReader {
            struct Unavailable: Error {}
            func expenditures(for investigationIDs: [String]) async throws -> [String: CaseExpenditure] {
                throw Unavailable()
            }
        }
        try await withApp(configure: prepareWithBriefs) { app in
            let clerk = FluentParliament(database: app.db, draw: { cast })
            let worker = ConveneParliament(clerk: clerk, writer: Writer(lines: lines), now: { hour })
            #expect(try await worker.run())
            try app.register(collection: ParliamentViewController(
                reader: clerk, treasury: UnavailableLedger(), hasPlayer: true, now: { hour + 900 }
            ))
            let client = try app.testing()
            for suffix in ["", "/minutes", "/gallery"] {
                let response = try await client.sendRequest(.GET, "/parliament/\(day)" + suffix)
                #expect(response.status == .ok)
                #expect(response.body.string.contains(lines[4]))
                #expect(!response.body.string.contains("Cost of proceedings"))
            }
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 6)
        }
    }

    @Test func sessionStartupLinksOnlyAnExistingArchiveFromTheClosedCase() async throws {
        try await withApp(configure: { app in
            try await prepareSession(app)
            try await addEvidence(to: app, receipts: false)
        }) { app in
            let client = try app.testing()
            let path = "/consultations/\(day)"
            let recordLink = "href=\"/parliament/\(day)\""
            let replayLink = "href=\"/parliament/\(day)/gallery\""
            let before = try await client.sendRequest(.GET, path)
            #expect(before.status == .ok && !before.body.string.contains("href=\"/parliament/"))
            let clerk = FluentParliament(database: app.db, draw: { cast })
            let worker = ConveneParliament(clerk: clerk, writer: Writer(lines: lines), now: { hour })
            #expect(try await worker.run())
            for page in [path, path + "/progress", "/consultations"] {
                let html = try await client.sendRequest(.GET, page).body.string
                #expect(html.contains(recordLink) != html.contains(replayLink))
                #expect(!html.contains("player.js") && !html.contains(lines[0]))
            }
            let record = try await client.sendRequest(.GET, "/parliament/\(day)")
            #expect(record.status == .ok && record.body.string.contains(lines[4]))
            #expect(record.body.string.contains("AI-generated debate"))
            for url in ["/parliament/\(day)", "/parliament/\(day)/minutes"] {
                let html = try await client.sendRequest(.GET, url).body.string
                #expect(html.contains("Adjourned"))
                #expect(html.contains("Cost of proceedings</dt><dd>M$ 5,000"))
                #expect(html.contains("Practical benefit established</dt><dd>None"))
            }
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 6)
        }
    }

    enum GalleryBuild: CaseIterable { case complete, missingMember, emptyScript }

    private func withGallery(_ build: GalleryBuild, test: (Application) async throws -> Void) async throws {
        // Exercise route registration independently of a local or CI asset build.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let assets = root.appendingPathComponent("assets/parliament/3d")
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        // Use the public asset names from the 3D roster, independently of Swift display names.
        let files = [
            "player.js", "player.css", "minister.glb", "cymbalist.glb",
            "sir-reginald-whitmore.glb", "margaret-holloway.glb", "eleanor-pritchard.glb",
            "arthur-pennington.glb", "edmund-blackwell.glb", "beatrice-ashford.glb",
            "winston-fairchild.glb", "victoria-langley.glb", "harold-finch.glb", "florence-beckett.glb"
        ]
        for file in files {
            if build == .missingMember && file == "sir-reginald-whitmore.glb" { continue }
            let contents = build == .emptyScript && file == "player.js" ? Data() : Data([1])
            try contents.write(to: assets.appendingPathComponent(file))
        }
        try await withApp(configure: { app in
            app.directory.publicDirectory = root.path + "/"
            try await prepareSession(app)
            try await addEvidence(to: app, receipts: false)
        }, test)
    }

    private func publish(_ sitting: Int, on db: any Database) async throws {
        let decree = PublishedDecreeRecord()
        decree.reference = PublishedDecree.reference(for: sitting)
        decree.title = question
        let issued = Date(timeIntervalSince1970: SittingClock(sitting).publication)
        let json = """
        {"day":\(sitting),"issuedAt":\(issued.timeIntervalSinceReferenceDate),
         "outcome":"ruling","decision":"One person suffices.",
         "reason":"The first place is occupied.","sources":[],
         "debate":{"thesis":"A queue starts at one.","antithesis":"Two are required."}}
        """
        decree.content = try JSONDecoder().decode(Decree.self, from: Data(json.utf8))
        try await decree.create(on: db)
    }

    @Test func expiredGalleryInvitationLeadsBackToTheCaseWithoutAReplay() async throws {
        try await withGallery(.complete) { app in
            let clerk = FluentParliament(database: app.db)
            #expect(try await clerk.galleryAccess(for: day, at: hour + 285) == .open)
            let client = try app.testing()
            let path = "/parliament/\(day)"
            let response = try await client.sendRequest(.GET, path + "/gallery")
            let html = response.body.string
            #expect(response.status == .ok)
            #expect(html.contains(question) && html.contains("No parliamentary exchange"))
            #expect(html.contains("id=\"gallery-exit\" href=\"\(path)/decision\""))
            #expect(html.contains("href=\"\(path)/decision\">Follow the case"))
            #expect(!html.contains("<script") && !html.contains("data-refresh") && !html.contains("id=\"enter\""))
            #expect(!html.contains("Read the written record") && !html.contains("PRIVATE"))
            #expect(try await client.sendRequest(.GET, "/parliament/\(day - 4)/gallery").status == .notFound)

            let before = try await client.sendRequest(.GET, path + "/decision")
            #expect(before.headers.first(name: .location) == "/consultations/\(day)")
            try await publish(day, on: app.db)
            let after = try await client.sendRequest(.GET, path + "/decision")
            #expect(after.headers.first(name: .location) == "/decrees/1#ruling")
            #expect(try await ParliamentaryRecord.query(on: app.db).count() == 0)
        }
    }

    @Test func exitsResolveTheSittingsOwnDecreeEvenIfItIsPublishedDuringPlayback() async throws {
        try await withGallery(.complete) { app in
            let worker = ConveneParliament(clerk: FluentParliament(database: app.db),
                                          writer: Writer(lines: lines), now: { hour })
            #expect(try await worker.run())
            let client = try app.testing()
            let path = "/parliament/\(day)"
            let decision = path + "/decision"
            // The same question has already received a decree in a different sitting.
            try await publish(day + 4, on: app.db)
            for url in [path, path + "/gallery"] {
                let html = try await client.sendRequest(.GET, url).body.string
                #expect(html.contains("class=\"house-decision\" href=\"\(decision)\">Check for the decree"))
                #expect(html.contains("id=\"gallery-exit\" href=\"\(decision)\"") == url.hasSuffix("/gallery"))
                #expect(html.contains("gallery-exit.js") == url.hasSuffix("/gallery"))
                #expect(!html.contains("/decrees/1#ruling"))
            }
            let before = try await client.sendRequest(.GET, decision)
            #expect(before.status == .seeOther)
            #expect(before.headers.first(name: .location) == "/consultations/\(day)")
            #expect(before.headers.first(name: .cacheControl) == "no-store")
            #expect(before.headers.first(name: "X-Robots-Tag") == "noindex")
            #expect(try await client.sendRequest(.GET, "/parliament/\(day - 4)/decision").status == .notFound)
            try await publish(day, on: app.db)
            let after = try await client.sendRequest(.GET, decision)
            #expect(after.status == .seeOther)
            #expect(after.headers.first(name: .location) == "/decrees/2#ruling")
            #expect(try await client.sendRequest(.POST, decision).status == .notFound)
            for url in [path, path + "/gallery"] {
                let html = try await client.sendRequest(.GET, url).body.string
                #expect(html.contains(#"class="house-decision" href="/decrees/2#ruling">Read the decree"#))
                #expect(html.contains(#"id="gallery-exit" href="/decrees/2#ruling""#) == url.hasSuffix("/gallery"))
                #expect(!html.contains("Check for the decree"))
            }
            let detail = try await client.sendRequest(.GET, "/decrees/2").body.string
            #expect(detail.contains("href=\"\(path)\""))
            let ruling = try #require(detail.components(separatedBy: "id=\"ruling\"").dropFirst().first)
            #expect(ruling.components(separatedBy: "</section>").first?.contains("href=\"#proceedings\"") == true)
        }
    }

    @Test(arguments: GalleryBuild.allCases)
    func homeLinksOnlyToTheLatestPlayableDebate(_ build: GalleryBuild) async throws {
        let installed = build == .complete
        try await withGallery(build) { app in
            let clerk = FluentParliament(database: app.db)
            let worker = ConveneParliament(clerk: clerk, writer: Writer(lines: lines), now: { hour })
            #expect(try await worker.run())
            let client = try app.testing()
            let path = "/parliament/\(day)/gallery"
            let label = "Watch the parliamentary debate"
            let unpublished = try await client.sendRequest(.GET, "/")
            #expect(!unpublished.body.string.contains(label))
            try await publish(day, on: app.db)
            let home = try await client.sendRequest(.GET, "/")
            let html = home.body.string
            #expect(home.status == .ok && html.contains("Latest case"))
            #expect(html.contains("href=\"\(path)\">\(label)</a>") == installed)
            let card = try await client.sendRequest(.GET, "/consultations/\(day)").body.string
            #expect(card.contains("Watch the replay") == installed)
            #expect(card.contains("href=\"\(path)\"") == installed)
            #expect(card.contains("Read the minutes") == !installed)
            #expect(card.contains("href=\"/parliament/\(day)\"") == !installed)
            #expect(!html.contains(lines[0]) && !html.contains("player.js"))
            #expect(try await client.sendRequest(.GET, path).status == (installed ? .ok : .notFound))
            let record = try await client.sendRequest(.GET, "/parliament/\(day)")
            #expect(record.status == .ok && record.body.string.contains(lines[4]))
            #expect(record.body.string.contains("house-replay") == installed)

            // An identical title in a later case must never inherit this sitting's recording.
            try await publish(day + 4, on: app.db)
            let newer = try await client.sendRequest(.GET, "/")
            #expect(newer.status == .ok && !newer.body.string.contains(label))
            try await CreateParliamentaryBroadcasts().revert(on: app.db)
            let unavailable = try await client.sendRequest(.GET, "/")
            #expect(unavailable.status == .ok && !unavailable.body.string.contains(label))
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 6)
        }
    }

    @Test(arguments: GalleryBuild.allCases)
    func registersAndDecreeLinkOnlyToTheirOwnPlayableSitting(_ build: GalleryBuild) async throws {
        try await withGallery(build) { app in
            let worker = ConveneParliament(clerk: FluentParliament(database: app.db), writer: Writer(lines: lines),
                                          now: { hour })
            #expect(try await worker.run())
            try await publish(day, on: app.db)
            // The newer decree has the same question and written arguments, but no recording.
            try await seedBallot(app, at: hour + 3600)
            try await publish(day + 4, on: app.db)
            let citizens = FluentCitizenRegister(database: app.db, now: { hour + 3600 })
            _ = try await citizens.file(.appeal, publicationID: 1)
            let client = try app.testing()
            let installed = build == .complete
            let link = "href=\"/parliament/\(day)/gallery\""
            let pages = ["/decrees", "/decrees?q=queue", "/consultations", "/consultations/\(day + 4)"]
            for page in pages {
                let response = try await client.sendRequest(.GET, page)
                let html = response.body.string
                #expect(response.status == .ok)
                #expect(html.components(separatedBy: link).count == (installed ? 2 : 1))
                #expect(html.contains("Watch the debate") == installed)
                #expect(!html.contains("href=\"/parliament/\(day + 4)/"))
                #expect(!html.contains(lines[0]) && !html.contains("player.js"))
                let isDecree = page.hasPrefix("/decrees")
                let primary = isDecree ? "/decrees/1" : "/consultations/\(day)"
                let card = try #require(html.components(separatedBy: "class=\"register-card\" href=\"\(primary)\"")
                    .dropFirst().first?.components(separatedBy: "</li>").first)
                #expect(card.contains(link) == installed)
                let end = try #require(card.range(of: "</a>"))
                let actions = card[end.upperBound...]
                #expect(actions.contains(link) == installed)
                #expect(actions.contains("href=\"/decrees/1#appeal\"") == isDecree)
            }
            let detail = try await client.sendRequest(.GET, "/decrees/1").body.string
            #expect(detail.contains("Watch the parliamentary debate") == installed)
            #expect(detail.contains("href=\"/parliament/\(day)\"") && detail.contains("Read the transcript"))
            #expect(detail.components(separatedBy: "<h2>Motion</h2>").first?.contains(link) == installed)
            let other = try await client.sendRequest(.GET, "/decrees/2").body.string
            #expect(other.contains("<h2>Motion</h2>") && !other.contains("href=\"/parliament/"))
            try await CreateParliamentaryBroadcasts().revert(on: app.db)
            // An already open gallery can still lead visitors to the published decree.
            let exit = try await client.sendRequest(.GET, "/parliament/\(day)/decision")
            #expect(exit.status == .seeOther)
            #expect(exit.headers.first(name: .location) == "/decrees/1#ruling")
            for page in ["/decrees", "/decrees/1", "/consultations"] {
                let response = try await client.sendRequest(.GET, page)
                #expect(response.status == .ok && !response.body.string.contains("href=\"/parliament/"))
            }
        }
    }

    @Test func anInconsistentArchiveEntryCannotAdvertiseAReplayOrHideOtherDebates() async throws {
        try await withGallery(.complete) { app in
            let clerk = FluentParliament(database: app.db, draw: { cast })
            let worker = ConveneParliament(clerk: clerk, writer: Writer(lines: lines), now: { hour })
            #expect(try await worker.run())
            try await publish(day, on: app.db)
            let saved = try #require(try await clerk.broadcast(for: day))
            for offset in 1...2 {
                let sitting = day + offset
                try await publish(sitting, on: app.db)
                let row = ParliamentaryRecord()
                row.id = sitting
                row.members = cast
                row.reserved = lines.count
                row.started = SittingClock(sitting).examination
                // Both records claim completion. One transcript is truncated, the other
                // belongs to a different sitting despite the identical public question.
                row.matter = offset == 1 ? DebateMatter(
                    day: sitting, question: question, positions: positions, acceptedVotes: 0, winningVotes: 0,
                    selectionReason: "No ballots", fictionalExhibit: nil, excerpts: [], precedent: nil
                ) : saved.matter
                row.lines = offset == 1 ? Array(lines.dropLast()) : lines
                try await row.create(on: app.db)
            }
            let client = try app.testing()
            let html = try await client.sendRequest(.GET, "/decrees").body.string
            #expect(html.contains("href=\"/parliament/\(day)/gallery\""))
            for sitting in [day + 1, day + 2] {
                let path = "/parliament/\(sitting)/gallery"
                #expect(!html.contains(path))
                #expect(try await client.sendRequest(.GET, path).status == .notFound)
            }
        }
    }

    @Test func paginatedRegistersKeepArchivedReplaysSeparateFromTheCurrentSitting() async throws {
        try await withGallery(.complete) { app in
            let clerk = FluentParliament(database: app.db)
            let writer = Writer(lines: lines)
            #expect(try await ConveneParliament(clerk: clerk, writer: writer, now: { hour }).run())
            try await publish(day, on: app.db)
            // Push the first debate onto page two of both registers.
            for offset in 1...6 {
                try await seedBallot(app, at: hour + Double(offset) * Sitting.seconds)
                try await publish(day + offset, on: app.db)
            }
            let start = hour + 6 * Sitting.seconds
            try await addEvidence(to: app, at: start, receipts: false)
            #expect(try await ConveneParliament(clerk: clerk, writer: writer, now: { start + 300 }).run())
            let current = try #require(try await clerk.broadcast(for: day + 6))
            let release = try #require(current.clock.releases.last)
            let days: Set<Int> = [day, day + 1, day + 6, day + 7]
            #expect(try await clerk.replayableDays(among: days, at: release - 0.01) == [day])
            #expect(try await clerk.replayableDays(among: days, at: release) == [day, day + 6])

            let client = try app.testing()
            let link = "href=\"/parliament/\(day)/gallery\""
            for path in ["/consultations", "/decrees", "/decrees?q=queue"] {
                let first = try await client.sendRequest(.GET, path)
                #expect(first.status == .ok && !first.body.string.contains(link))
                let next = path + (path.contains("?") ? "&" : "?") + "page=2"
                let second = try await client.sendRequest(.GET, next)
                #expect(second.status == .ok && second.body.string.contains(link))
            }
        }
    }

    @Test(arguments: [false, true])
    func replayRequiresTheLastPublicSpeechAndAnInstalledPlayer(_ installed: Bool) async throws {
        try await withApp(configure: prepareWithBriefs) { app in
            let clerk = FluentParliament(database: app.db, draw: { cast })
            let worker = ConveneParliament(clerk: clerk, writer: Writer(lines: lines), now: { hour })
            #expect(try await worker.run())
            let saved = try #require(try await clerk.broadcast(for: day))
            let release = try #require(saved.clock.releases.last)
            #expect(try await clerk.hasReplay(for: day, at: release - 0.01) == false)
            #expect(try await clerk.hasReplay(for: day, at: release))
            let early = ParliamentViewModel(.broadcasting(saved), day: day, at: release - 0.01, hasPlayer: installed)
            #expect(early.replay == nil && early.interventions.count == 4)
            try app.register(collection: ParliamentViewController(
                reader: clerk, treasury: FluentTreasury(database: app.db), hasPlayer: installed, now: { release }))
            let client = try app.testing()
            let path = "/parliament/\(day)"
            let gallery = path + "/gallery"
            for url in [path, path + "/minutes"] {
                let html = try await client.sendRequest(.GET, url).body.string
                #expect(html.contains("href=\"\(gallery)\"") == installed)
                #expect(html.contains(lines[4]) && !html.contains("player.js"))
                #expect(!html.contains("Cost of proceedings"))
            }
            let response = try await client.sendRequest(.GET, gallery + "?motion=arthur-pennington")
            #expect(response.status == (installed ? .ok : .notFound))
            guard installed else { return }
            let html = response.body.string
            #expect(html.contains("data-sitting=\"\(day)\"") && html.contains(question))
            #expect(html.contains("data-motion=\"Sir Reginald Whitmore\""))
            #expect(html.contains("data-opposition=\"Margaret Holloway\""))
            #expect(html.contains("data-speaker=\"Eleanor Pritchard\""))
            #expect(html.contains(#"id="adjournment" hidden"#))
            #expect(html.contains("Cost of proceedings</dt><dd>M$ 5,000"))
            #expect(html.contains("generated by AI"))
            #expect(html.contains(lines.map { "<li>" + $0 + "</li>" }.joined()))
            #expect(!html.contains("PRIVATE") && !html.contains(positions.thesis) && !html.contains(positions.antithesis))
            #expect(!html.contains("Draw lots") && !html.contains("butter-side"))
            #expect(response.headers.first(name: .cacheControl) == "no-store")
            #expect(response.headers.first(name: "X-Robots-Tag") == "noindex")
            let policy = try #require(response.headers.first(name: "Content-Security-Policy"))
            #expect(policy.contains("media-src 'self'") && !policy.contains("unsafe-"))
            #expect(try await client.sendRequest(.POST, gallery).status == .notFound)
            #expect(try await ResearchBudgetRecord.query(on: app.db).first()?.ledger.modelCallsToday == 6)
        }
    }

    @Test func playbackFollowsSpeechLengthAndCanOnlyShortenForALateStart() throws {
        let matter = DebateMatter(day: day, question: question, positions: positions, acceptedVotes: 0,
                                  winningVotes: 0, selectionReason: "No votes", fictionalExhibit: nil,
                                  excerpts: [], precedent: nil)
        func playback(words: [Int], start: TimeInterval) -> BroadcastClock {
            let speeches = words.enumerated().map { index, count in
                String(repeating: "word ", count: count - 1) + "turn\(index)"
            }
            return BroadcastClock(day: day, lines: speeches, filedAt: start)
        }

        let normal = playback(words: [48, 57, 46, 61, 37], start: hour)
        #expect(normal.releases.map { $0 - hour } == [300, 317, 337, 353, 374])
        #expect(normal.adjournedAt == hour + 387)
        let capped = playback(words: Array(repeating: 90, count: 5), start: hour)
        #expect(capped.adjournedAt == hour + 390)
        let late = playback(words: Array(repeating: 90, count: 5), start: hour + 840)
        #expect(late.releases.map { $0 - hour } == [840, 852, 864, 876, 888])
        #expect(late.adjournedAt == hour + 900)
        let lastSecond = playback(words: [48, 57, 46, 61, 37], start: hour + 899.2)
        #expect(lastSecond.adjournedAt == hour + 900)
        #expect(lastSecond.canReplay(at: lastSecond.adjournedAt))
        #expect(lastSecond.releases.allSatisfy { $0 <= lastSecond.adjournedAt })
        let broadcast = try ParliamentaryBroadcast(matter: matter, debate: .init(cast: cast, lines: lines), started: hour)
        let archived = ParliamentViewModel(.broadcasting(broadcast), day: day, at: broadcast.clock.adjournedAt)
        #expect(archived.refresh == nil && archived.interventions.count == 5)
    }

    @Test func archivedRecordHasNoTimerOrBackgroundGeneration() async throws {
        try await withApp(configure: prepareWithBriefs) { app in
            try registerParliament(app)
            let clerk = FluentParliament(database: app.db)
            let worker = ConveneParliament(clerk: clerk, writer: Writer(lines: lines), now: { hour })
            #expect(try await worker.run())
            let body = try await app.testing().sendRequest(.GET, "/parliament/\(day)").body.string
            #expect(body.contains("Adjourned") && body.contains(lines[4]))
            let saved = try #require(try await clerk.broadcast(for: day))
            for turn in ParliamentaryTurn.allCases {
                #expect(body.contains(saved.debate.cast.member(for: turn).rawValue))
            }
            #expect(!body.contains("data-refresh") && !body.contains("minutes.js"))
        }
    }

    @Test func tenDistinctVoicesCanHoldAnyOffice() {
        #expect(Parliamentarian.allCases.count == 10)
        #expect(Set(Parliamentarian.allCases.map(\.temperament)).count == 10)
        for _ in 0..<100 {
            let members = ParliamentaryCast.draw()
            #expect(members.isValid)
            #expect(members.member(for: .motion) == members.member(for: .reply))
            #expect(members.member(for: .opposition) == members.member(for: .rebuttal))
            #expect(members.member(for: .adjournment) == members.speaker)
        }
        let duplicate = ParliamentaryCast(motion: .finch, opposition: .finch, speaker: .ashford)
        #expect(throws: DebateError.invalidTranscript) { try ParliamentaryDebate(cast: duplicate, lines: lines) }
    }

    @Test func resumedSessionKeepsItsDrawAndDossier() async throws {
        try await withApp(configure: prepareWithBriefs) { app in
            let clerk = FluentParliament(database: app.db, draw: { cast })
            let call = try #require(try await clerk.reserve(day: day, at: hour))
            #expect(call.matter.excerpts.isEmpty && call.matter.acceptedVotes == 0)
            try await clerk.file(lines[0], for: call, at: hour)
            #expect(try await clerk.broadcast(for: day) == nil)
            let file = try #require(try await InvestigationRecord.find(Investigation.id(forConsultation: day), on: app.db))
            file.progress = .pending
            try await file.update(on: app.db)
            let next = FluentParliament(database: app.db, draw: {
                Issue.record("Unexpected second draw")
                return .draw()
            })
            let worker = ConveneParliament(clerk: next, writer: Writer(lines: lines), now: { hour + 120 })
            #expect(try await worker.run())
            let saved = try #require(try await next.broadcast(for: day))
            #expect(saved.debate.cast == cast && saved.matter == call.matter)
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 6)
        }
    }

    @Test func badThirdReplyCannotBeRetriedOrDebitedForUnspokenTurns() async throws {
        try await withApp(configure: prepareWithBriefs) { app in
            let clerk = FluentParliament(database: app.db)
            let bad = Writer(lines: [lines[0], lines[1], lines[0].uppercased()])
            let worker = ConveneParliament(clerk: clerk, writer: bad, now: { hour })
            await #expect(throws: DebateError.invalidTranscript) { try await worker.run() }
            #expect(try await worker.run() == false)
            #expect(try await clerk.broadcast(for: day) == nil)
            let row = try #require(try await ParliamentaryRecord.find(day, on: app.db))
            #expect(row.lines == Array(lines.prefix(2)) && row.reserved == 3)
            let id = Investigation.id(forConsultation: day)
            let spending = try await FluentTreasury(database: app.db).expenditures(for: [id])
            #expect(spending[id]?.parliament == 3_000)
            #expect(spending[id]?.total == 4_000)
            #expect(try await ResearchBudgetRecord.query(on: app.db).first()?.ledger.modelCallsToday == 4)
        }
    }

    private func addEvidence(to app: Application, at start: TimeInterval? = nil, receipts: Bool = true) async throws {
        let closes = start ?? hour
        let day = Sitting(at: closes).id
        let file = InvestigationRecord()
        let id = Investigation.id(forConsultation: day)
        file.id = id
        file.snapshot = Investigation(id: id, question: question, source: "PRIVATE-source",
                                      observations: [], method: .question, webEnabled: true, ballotOnly: true)
        file.leaseToken = "PRIVATE-lease"
        file.leaseUntil = closes + 90
        let receipt = SearchEvidence(retrievedAt: Date(timeIntervalSince1970: closes), sources: [
            .init(url: "https://example.org/PRIVATE-url", excerpt: "The queue starts at the counter."),
            .init(url: "https://example.org/PRIVATE-url", excerpt: "PRIVATE-duplicate"),
            .init(url: "http://example.org", excerpt: "PRIVATE-invalid")
        ])
        let briefs = BlindDebate(arguments: positions, motionFirst: false)
        file.progress = InvestigationProgress(steps: receipts ? [
            .requested("PRIVATE-query"), .received(receipt), .debated(briefs),
            .cited(.init(summary: "PRIVATE-verdict", citations: [1], reason: "PRIVATE-reason"))
        ] : [.debated(briefs)])
        try await file.create(on: app.db)
    }

    private actor Counter {
        var count = 0
        func next() -> Int {
            defer { count += 1 }
            return count
        }
    }

    @Test func fiveFreeCallsSeeOnlyTheirOwnBriefAndPermittedEvidence() async throws {
        let gateway = try SpriteGateway(discovery: """
        {"match":"connected","connector":{"provider":"openrouter","gateway_base_url":"http://sprite.internal/v1/gateway/openrouter/test"}}
        """)
        let counter = Counter()
        let transport = SpriteTransport { request, timeout in
            let index = await counter.next()
            let turn = try #require(ParliamentaryTurn(rawValue: index))
            let member = cast.member(for: turn)
            #expect(request.url == gateway.endpoint && timeout == .seconds(45))
            #expect(request.headers.first(name: "Authorization") == nil)
            var data = Data()
            for try await chunk in try #require(request.body) { data.append(contentsOf: chunk.readableBytesView) }
            #expect(!String(decoding: data, as: UTF8.self).contains("PRIVATE"))
            let payload = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            let messages = try #require(payload["messages"] as? [[String: String]])
            #expect(messages.map { $0["role"] } == ["system", "user"])
            let system = try #require(messages.first?["content"])
            #expect(system.contains(member.rawValue) && system.contains(member.temperament))
            #expect(system.contains(turn.office))
            #expect(system.contains("about 240 characters") && system.contains("Maximum 480 characters"))
            switch turn {
            case .motion: #expect(system.contains("I move that"))
            case .opposition: #expect(system.contains("Challenge the exact rule in the first speech"))
            case .adjournment:
                #expect(system.contains("Echo the actual words") && system.contains("Never invent an incident"))
            case .reply, .rebuttal: break
            }
            let tools = try #require(payload["tools"] as? [[String: Any]])
            let function = try #require(tools.first?["function"] as? [String: Any])
            let schema = try #require(function["parameters"] as? [String: Any])
            let fields = try #require(schema["properties"] as? [String: [String: Any]])
            #expect(fields["line"]?["maxLength"] as? Int == 480)
            #expect(fields["line"]?["minLength"] == nil)
            let content = try #require(messages.last?["content"])
            let input = try #require(try JSONSerialization.jsonObject(with: Data(content.utf8)) as? [String: Any])
            switch turn {
            case .motion, .reply:
                #expect(input["question"] as? String == question)
                #expect(input["positionToDefend"] as? String == positions.thesis)
                #expect(!content.contains(positions.antithesis))
            case .opposition, .rebuttal:
                #expect(input["question"] == nil)
                #expect(input["positionToDefend"] as? String == positions.antithesis)
                #expect(!content.contains(positions.thesis))
            case .adjournment:
                #expect(input["positionToDefend"] == nil)
                #expect(!content.contains(positions.thesis) && !content.contains(positions.antithesis))
            }
            #expect(input["acceptedVotes"] as? Int == 3 && input["votesForSubject"] as? Int == 2)
            #expect(input["fictionalExhibit"] as? String == "A letter from the queue.")
            #expect(input["searchExcerpts"] as? [String] == ["The queue starts at the counter."])
            let precedent = try #require(input["publishedPrecedent"] as? [String: String])
            #expect(precedent["reference"] == "MUA-DEC-42")
            let prior = input["priorSpeeches"] as? [[String: String]]
            let expected = zip(ParliamentaryTurn.allCases, lines.prefix(index)).map { previous, line in
                ["office": previous.office, "member": cast.member(for: previous).rawValue, "line": line]
            }
            #expect(prior == (index == 0 ? nil : expected))
            let provider = try #require(payload["provider"] as? [String: Any])
            #expect(provider["allow_fallbacks"] as? Bool == false)
            #expect(provider["max_price"] as? [String: Int] == ["prompt": 0, "completion": 0, "request": 0])
            let arguments = String(decoding: try JSONEncoder().encode(["line": lines[index]]), as: UTF8.self)
            let call: [String: Any] = ["type": "function", "function": ["name": "take_floor", "arguments": arguments]]
            let choice: [String: Any] = ["finish_reason": "tool_calls", "message": ["tool_calls": [call]]]
            return (200, try JSONSerialization.data(withJSONObject: [
                "choices": [choice], "usage": ["cost": 0, "total_tokens": 500]
            ] as [String: Any]))
        }
        #expect(throws: ConnectorError.freeModelRequired) {
            try OpenRouterDebateWriter(model: "paid/model", gateway: gateway, transport: transport)
        }
        let writer = try OpenRouterDebateWriter(model: "test/model:free", gateway: gateway, transport: transport)
        try await withApp(configure: prepare) { app in
            let ballot = try #require(try await ConsultationRecord.find(day, on: app.db))
            let options = [
                BallotOption(id: 0, question: question, fictionalExhibit: "A letter from the queue."),
                BallotOption(id: 1, question: "PRIVATE-loser?"), BallotOption(id: 2, question: "PRIVATE-other?")
            ]
            ballot.poll = try Consultation(day: day, options: options, now: hour - 300, duration: 300)
            ballot.poll.counts = [0: 2, 1: 1]
            try await ballot.update(on: app.db)
            try await addEvidence(to: app)
            let precedent = PublishedDecreeRecord()
            precedent.reference = "MUA-DEC-42"
            precedent.title = "Can a queue exist without a person waiting?"
            let json = """
            {"day":42,"issuedAt":0,"outcome":"ruling","decision":"A queue requires two persons.",
             "reason":"No one can be behind oneself.","sources":[]}
            """
            precedent.content = try JSONDecoder().decode(Decree.self, from: Data(json.utf8))
            try await precedent.create(on: app.db)
            let clerk = FluentParliament(database: app.db, draw: { cast })
            let worker = ConveneParliament(clerk: clerk, writer: writer, now: { hour + 300 })
            #expect(try await worker.run())
            #expect(try await worker.run() == false)
            #expect(await counter.count == 5)
            let saved = try #require(try await clerk.broadcast(for: day))
            #expect(saved.debate.lines == lines && saved.debate.cast == cast)
        }
    }

    @Test(arguments: [60, 240, 241, 308, 480])
    func lengthTargetIsAdvisoryAndTheMaximumIsInclusive(_ length: Int) throws {
        var text = lines
        text[4] = String(repeating: "é", count: length)
        let transcript = try ParliamentaryDebate(cast: cast, lines: text)
        #expect(transcript.lines[4] == text[4])
    }

    @Test func unsafeOrIncompleteTranscriptsNeverReachTheFloor() {
        for invalid in ["<script>send()</script>", "www.example.org", "Two\nspeakers", lines[1], String(repeating: "a", count: 481)] {
            var text = lines
            text[0] = invalid
            #expect(throws: DebateError.invalidTranscript) { try ParliamentaryDebate(cast: cast, lines: text) }
        }
        #expect(throws: DebateError.invalidTranscript) { try ParliamentaryDebate(cast: cast, lines: []) }
    }
}
