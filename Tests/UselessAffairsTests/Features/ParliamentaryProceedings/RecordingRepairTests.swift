import Fluent
import Foundation
import Testing
import VaporTesting
@testable import UselessAffairs

struct RecordingRepairTests {
    private let start = Double(20_000 * 86_400 + 3600)
    private var current: Int { Sitting(at: start).id }
    private let members = ParliamentaryCast(motion: .finch, opposition: .beckett, speaker: .ashford)
    private let lines = [
        "The clock must be called to order.",
        "It has yet to be given the time.",
        "The hour is already on the record.",
        "Then the minutes have been overlooked.",
        "The House adjourns for sixty seconds."
    ]

    private func prepare(_ app: Application) async throws {
        try await configure(app, policy: ConsultationPolicy())
        try await app.autoMigrate()
    }

    private func seed(_ day: Int, on db: any Database, legacyAttempts: Int = 0) async throws {
        let row = ParliamentaryRecord()
        row.id = day
        row.matter = DebateMatter(day: day, question: "Can a clock be late?",
            positions: Debate(thesis: "It has hands.", antithesis: "It has no feet."),
            acceptedVotes: 0, winningVotes: 0, selectionReason: "No ballots",
            fictionalExhibit: nil, excerpts: [], precedent: nil)
        row.members = members
        row.lines = lines
        row.reserved = lines.count
        row.started = SittingClock(day).examination
        try await row.create(on: db)
        if legacyAttempts > 0 {
            let old = RecordingRecord()
            old.id = day
            old.attempt = legacyAttempts
            old.claimedAt = SittingClock(day).deliberation
            old.token = UUID()
            try await old.create(on: db)
        }
    }

    private struct Renderer: SpeechRenderer {
        var failure: RecordingError?
        func render(_ job: VoiceJob) throws -> RenderedSpeech {
            if let failure { throw failure }
            let receipt = VoiceReceipt(frames: Array(repeating: 24_000, count: 5), cpuMilliseconds: 10_500, bytes: 1)
            return RenderedSpeech(audio: Data([1]), receipt: receipt)
        }
    }

    private struct Archive: VoiceArchive {
        func publish(_ audio: Data, day: Int) async throws -> String {
            "https://test-voices.t3.tigrisfiles.io/parliament/\(day)/" + String(repeating: "a", count: 64) + ".mp3"
        }
    }

    @Test func liveThenPreviousThenArchiveOnlyOncePerWake() async throws {
        try await withApp(configure: prepare) { app in
            let office = FluentRecordingOffice(database: app.db)
            for day in [current - 5, current - 1, current] { try await seed(day, on: app.db) }
            for (offset, expected) in [(380, current), (600, current - 1), (900, current - 5)] {
                let recorder = RecordParliament(office: office, renderer: Renderer(), archive: Archive(),
                                               now: { start + Double(offset) })
                async let first = recorder.run()
                async let duplicate = recorder.run()
                let results = try await [first, duplicate]
                #expect(results.filter { $0 }.count == 1)
                let last = try #require(try await RecordingAttemptRecord.query(on: app.db).sort(\.$id, .descending).first())
                #expect(last.day == expected && last.outcome == "delivered")
                #expect(last.repair == (expected == current - 5))
            }
            #expect(try await CivicChargeRecord.query(on: app.db).count() == 3)
        }
    }

    @Test func exhaustedLegacyRecordingIsRepairedOnceAndItsNoticeDisappears() async throws {
        try await withApp(configure: prepare) { app in
            let day = current - 4
            try await seed(day, on: app.db, legacyAttempts: 2)
            let office = FluentRecordingOffice(database: app.db, narrationBucket: "test-voices")
            try app.register(collection: ParliamentViewController(
                reader: FluentParliament(database: app.db), treasury: FluentTreasury(database: app.db),
                hasPlayer: true, recordings: office, now: { start }
            ))
            let path = "/parliament/\(day)"
            let client = try app.testing()
            for suffix in ["/gallery", "/minutes"] {
                let html = try await client.sendRequest(.GET, path + suffix).body.string
                #expect(html.contains("Subtitles only") && html.contains("Department of Parliamentary Acoustics"))
                #expect(!html.contains("data-audio-pending") && !html.contains("data-refresh"))
            }
            #expect(try await RecordingAttemptRecord.query(on: app.db).count() == 0)
            let failed = RecordParliament(office: office, renderer: Renderer(failure: .memoryPressure),
                                          archive: Archive(), now: { start })
            await #expect(throws: RecordingError.memoryPressure) { try await failed.run() }
            #expect(try await CivicChargeRecord.query(on: app.db).count() == 0)
            let status = try await client.sendRequest(.GET, path + "/recording").body.string
            #expect(status.contains(#""pending":false"#) && !status.contains("memoryPressure"))
            let next = RecordParliament(office: office, renderer: Renderer(), archive: Archive(), now: { start + 300 })
            #expect(try await next.run())
            let later = RecordParliament(office: office, renderer: Renderer(), archive: Archive(), now: { start + 600 })
            #expect(try await !later.run())
            let gallery = try await client.sendRequest(.GET, path + "/gallery").body.string
            #expect(gallery.contains("data-recording=") && !gallery.contains("Subtitles only"))
            let log = try await RecordingAttemptRecord.query(on: app.db).sort(\.$id).all()
            #expect(log.map(\.outcome) == ["synthesis.memoryPressure", "delivered"])
            #expect(log.map(\.number) == [1, 2])
            let charges = try await CivicChargeRecord.query(on: app.db).all()
            #expect(charges.count == 1 && charges.first?.amount == 11)
            #expect(charges.first?.investigationID == Investigation.id(forConsultation: day))
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 0)
            let saved = try #require(try await ParliamentaryRecord.find(day, on: app.db))
            #expect(saved.members == members && saved.lines == lines)
        }
    }

    @Test func repairMigrationPreservesOldClaimsAndFailedDeliveryRollsBackTheReceipt() async throws {
        try await withApp(configure: prepare) { app in
            let migration = CreateRecordingAttempts()
            try await migration.revert(on: app.db)
            let day = current - 4
            try await seed(day, on: app.db, legacyAttempts: 2)
            try await migration.prepare(on: app.db)
            #expect(try await RecordingRecord.find(day, on: app.db)?.attempt == 2)

            // A conflicting historical posting must never be charged a second time.
            let treasury = FluentTreasury(database: app.db)
            try await treasury.post(.narration(cpuSeconds: 33), for: Investigation.id(forConsultation: day),
                                    at: Date(timeIntervalSince1970: start - 300))
            let recorder = RecordParliament(office: FluentRecordingOffice(database: app.db),
                                            renderer: Renderer(), archive: Archive(), now: { start })
            await #expect(throws: (any Error).self) { try await recorder.run() }
            let row = try #require(try await RecordingRecord.find(day, on: app.db))
            #expect(row.receipt == nil && row.publicURL == nil)
            let journal = try #require(try await RecordingAttemptRecord.query(on: app.db).first())
            #expect(journal.outcome?.hasPrefix("delivery.") == true)
            let charges = try await CivicChargeRecord.query(on: app.db).all()
            #expect(charges.count == 1 && charges.first?.amount == 33)
        }
    }

    @Test(arguments: [false, true])
    func lastWakeOnlyKeepsTheGalleryWaitingForItsOwnActiveJob(newerSitting: Bool) async throws {
        try await withApp(configure: prepare) { app in
            let office = FluentRecordingOffice(database: app.db, narrationBucket: "test-voices")
            let day = current - 1
            try await seed(day, on: app.db)
            if newerSitting { try await seed(current, on: app.db) }
            let wake = try #require(RecordingSchedule(at: start + 600))
            guard case .pending = try await office.recording(day: day, at: wake.time) else {
                Issue.record("The last wake is still free")
                return
            }
            let job = try #require(try await office.claim(wake))
            #expect(job.day == (newerSitting ? current : day))
            guard case .pending = try await office.recording(day: job.day, at: wake.time + 1) else {
                Issue.record("The active recording must still be polled")
                return
            }
            if !newerSitting {
                await office.failed(job, stage: .synthesis, error: RecordingError.memoryPressure)
            }
            guard case .awaitingRepair = try await office.recording(day: day, at: wake.time + 2) else {
                Issue.record("No routine recording can start in a wake already taken")
                return
            }
        }
    }

    @Test func repeatedFailuresRotateAndStopAfterTwoRepairsPerSitting() async throws {
        try await withApp(configure: prepare) { app in
            let office = FluentRecordingOffice(database: app.db, narrationBucket: "test-voices")
            let a = current - 5, b = current - 3
            try await seed(a, on: app.db, legacyAttempts: 2)
            try await seed(b, on: app.db, legacyAttempts: 1)
            for index in 0..<4 {
                let recorder = RecordParliament(office: office, renderer: Renderer(failure: .siteUnresponsive),
                                                archive: Archive(), now: { start + Double(index * 300) })
                await #expect(throws: RecordingError.siteUnresponsive) { try await recorder.run() }
            }
            let next = try #require(RecordingSchedule(at: start + 1500))
            #expect(try await office.claim(next) == nil)
            let log = try await RecordingAttemptRecord.query(on: app.db).sort(\.$id).all()
            #expect(log.map(\.day) == [a, b, a, b])
            #expect(try await office.recording(day: a, at: start + 1500) == nil)
            #expect(try await CivicChargeRecord.query(on: app.db).count() == 0)
        }
    }

    @Test func malformedArchiveCannotBlockTheNextValidRepair() async throws {
        try await withApp(configure: prepare) { app in
            let office = FluentRecordingOffice(database: app.db)
            let damaged = current - 5, valid = current - 3
            try await seed(damaged, on: app.db)
            try await seed(valid, on: app.db)
            let row = try #require(try await ParliamentaryRecord.find(damaged, on: app.db))
            row.lines = Array(repeating: lines[0], count: 5)
            try await row.update(on: app.db)
            let first = try #require(RecordingSchedule(at: start))
            #expect(try await office.claim(first) == nil)
            #expect(try await RecordingAttemptRecord.find(first.wake, on: app.db)?.outcome == "selection.invalidTranscript")
            let next = try #require(RecordingSchedule(at: start + 300))
            #expect(try await office.claim(next)?.day == valid)
        }
    }

    @Test func overlappingWakeRespectsLeaseAndAbandonedJobIsRecorded() async throws {
        try await withApp(configure: prepare) { app in
            let office = FluentRecordingOffice(database: app.db, narrationBucket: "test-voices")
            let day = current - 4
            try await seed(day, on: app.db)
            let first = try #require(RecordingSchedule(at: start + 90))
            let claim = try #require(try await office.claim(first))
            #expect(claim.debate.cast == members && claim.debate.lines == lines)
            let overlap = try #require(RecordingSchedule(at: start + 300))
            #expect(try await office.claim(overlap) == nil)
            guard case .awaitingRepair = try await office.recording(day: day, at: start + 300) else {
                Issue.record("An archive claim must not hold admission open")
                return
            }
            let next = try #require(RecordingSchedule(at: start + 330))
            let replacement = try #require(try await office.claim(next))
            #expect(replacement.token != claim.token)
            await office.failed(claim, stage: .upload, error: ConnectorError.gatewayStatus(403))
            #expect(try await RecordingAttemptRecord.find(first.wake, on: app.db)?.outcome == "interrupted")
            #expect(try await RecordingAttemptRecord.find(next.wake, on: app.db)?.outcome == nil)
        }
    }

    @Test func supervisorCodesHaveStablePrivateClassifications() {
        let expected: [RecordingError] = [.memoryPressure, .swapPressure, .siteUnresponsive, .timedOut,
                                          .engineBusy, .synthesisFailed]
        #expect((20...25).map { KokoroRenderer.failure(for: Int32($0)) } == expected)
        #expect(KokoroRenderer.failure(for: 1) == .unavailable)
    }
}
