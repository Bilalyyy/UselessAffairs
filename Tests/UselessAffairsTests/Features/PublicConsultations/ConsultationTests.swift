import Fluent
import FluentSQLiteDriver
import Foundation
import NIOCore
import NIOHTTP1
import Testing
import VaporTesting
@testable import UselessAffairs

struct ConsultationTests {
    private let options = [7, 2, 5].map { BallotOption(id: $0, question: "Question \($0)") }

    private func prepare(_ app: Application) async throws {
        try await configure(app)
        try await app.autoMigrate()
    }

    private func seed(_ db: any Database, day: Int = 21000, ids: [Int] = [2, 0, 1]) async throws {
        var edition = TopicEdition(day: day)
        edition.topics = ["A <script>alert(\(day))</script>", "B \(day)", "C \(day)"].map {
            Topic(question: $0, subject: "private subject", domain: "test", method: "test", angle: "test", query: "secret query")
        }
        edition.shortlist = ids
        let row = TopicRecord()
        row.id = day
        row.edition = edition
        row.slate = edition.slate
        row.busyUntil = 0
        try await row.create(on: db)
    }

    @Test func persistedScheduleIsOptionalAndExplicitConfigurationWins() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        #expect(try ConsultationPolicy.scheduleSetting(nil, file: file) == nil)
        try "sessions\n".write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(try ConsultationPolicy.scheduleSetting(nil, file: file) == "sessions")
        #expect(try ConsultationPolicy.scheduleSetting("paris", file: file) == "paris")
        try Data([0xff]).write(to: file)
        #expect(throws: (any Error).self) { try ConsultationPolicy.scheduleSetting(nil, file: file) }
    }

    @Test func boundsAndDefaults() throws {
        let policy = try ConsultationPolicy()
        #expect(policy.duration == 86400)
        #expect(policy.firstDuration == 86400)
        for invalid in ["0", "-1", "one", "604801"] {
            #expect(throws: ConsultationError.configuration) { try ConsultationPolicy(duration: invalid) }
        }
        #expect(throws: ConsultationError.configuration) { try ConsultationPolicy(enabled: "maybe") }
    }

    @Test func priorRankingBreaksTiesOnlyAmongLeaders() throws {
        var poll = try Consultation(day: 1, options: options, now: 100, duration: 60)
        #expect(poll.report(at: 159.9) == nil)
        #expect(poll.report(at: 160)?.winner.id == 7)
        _ = try poll.cast(5, duplicate: false, at: 100)
        _ = try poll.cast(2, duplicate: false, at: 159.9)
        let report = try #require(poll.report(at: 160))
        #expect(report.winner.id == 2)
        #expect(report.margin == 0)
        #expect(throws: ConsultationError.closed) { try poll.cast(5, duplicate: false, at: 160) }
    }

    @Test func recommendationsOnlyExplainADifferentOutcomeAndDatesUseUTC() throws {
        var poll = try Consultation(day: 1, options: options, now: 86_370, duration: 60)
        let live = ConsultationViewModel(poll: poll, now: 86_380, token: nil, voted: false, archive: .empty)
        #expect(live.openedOn == "1970-01-01 23:59")
        #expect(live.closedOn == "1970-01-02 00:00")
        #expect(live.deadline == "1970-01-02T00:00:30Z")
        #expect(live.seconds == 50)
        #expect(live.recommendation == nil)
        let abstention = ConsultationViewModel(poll: poll, now: poll.closes, token: nil, voted: false, archive: .empty)
        #expect(abstention.recommendation == nil)
        _ = try poll.cast(2, duplicate: false, at: 86_390)
        let other = ConsultationViewModel(poll: poll, now: poll.closes, token: nil, voted: false, archive: .empty)
        #expect(other.recommendation == options.first?.question)
        _ = try poll.cast(7, duplicate: false, at: 86_395)
        let tied = ConsultationViewModel(poll: poll, now: poll.closes, token: nil, voted: false, archive: .empty)
        #expect(tied.recommendation == nil)
    }

    @Test func sensitivityUsesActualDistributionAndPreservesAllVotes() throws {
        var poll = try Consultation(day: 1, options: options, now: 0, duration: 60)
        _ = try poll.cast(7, duplicate: false, at: 0)
        for _ in 0..<5 { _ = try poll.cast(2, duplicate: false, at: 10) }
        #expect(poll.flagged.isEmpty)
        _ = try poll.cast(5, duplicate: false, at: 19)
        _ = try poll.cast(2, duplicate: true, at: 19)
        _ = try poll.cast(99, duplicate: false, at: 19)
        let report = try #require(poll.report(at: 60))
        #expect(report.winner.id == 2)
        #expect(report.accepted == 7)
        #expect(report.margin == 4)
        #expect(report.unusual == 6)
        #expect(report.sensitive)
        #expect(poll.duplicates == 1 && poll.invalid == 1)
        for _ in 0..<2 { _ = try poll.cast(2, duplicate: false, at: 20) }
        #expect(poll.report(at: 60)?.sensitive == false)
    }

    @Test func durableDeadlinesAndIdempotentOpening() async throws {
        try await withApp(configure: prepare) { app in
            try await seed(app.db)
            try await seed(app.db, day: 21001)
            let policy = try ConsultationPolicy(firstDuration: "60")
            let store = FluentConsultations(database: app.db, now: { 100 })
            let first = try await store.open(day: 21000, policy: policy)
            #expect(first.closes == 160)
            let again = try await store.open(day: 21000, policy: .init(duration: "90"))
            #expect(again.closes == first.closes)
            await #expect(throws: ConsultationError.overlapping) { try await store.open(day: 21001, policy: policy) }
            let after = FluentConsultations(database: app.db, now: { 160 })
            await #expect(throws: ConsultationError.closed) { try await after.vote(day: 21000, candidate: 1, marker: "late") }
            let next = try await after.open(day: 21001, policy: policy)
            #expect(next.closes == 160 + 86400)
            let other = try await after.archive(.excluding(21001), page: 1, through: nil, at: 160)
            #expect(other?.entries.map(\.day) == [21000])
            let period = BudgetPeriod(Date(timeIntervalSince1970: 160))
            let statement = try await FluentTreasury(database: app.db).expenditure(in: period)
            #expect(statement.openings == ServiceTotal(units: 2, amount: 1_000))
            #expect(statement.total == 1_000)
        }
    }

    @Test func openingAnotherBallotClearsOnlyClosedMarkersAndPreservesResults() async throws {
        try await withApp(configure: prepare) { app in
            try await seed(app.db)
            try await seed(app.db, day: 21001)
            let policy = try ConsultationPolicy(duration: "60")
            let first = FluentConsultations(database: app.db, now: { 100 })
            _ = try await first.open(day: 21000, policy: policy)
            #expect(try await first.vote(day: 21000, candidate: 1, marker: "first") == .accepted)
            #expect(try await first.vote(day: 21000, candidate: 2, marker: "first") == .duplicate)
            await #expect(throws: ConsultationError.overlapping) { try await first.open(day: 21001, policy: policy) }
            #expect(try await first.participated("first"))

            let next = FluentConsultations(database: app.db, now: { 160 })
            _ = try await next.open(day: 21001, policy: policy)
            #expect(try await !next.participated("first"))
            #expect(try await next.vote(day: 21001, candidate: 0, marker: "second") == .accepted)
            // A wake during the previous investigation's backoff must leave the new vote alone.
            let previous = try #require(try await ConsultationSchedule.find(21000, on: app.db))
            previous.nextAttempt = 300
            try await previous.update(on: app.db)
            _ = try await FluentWinningCaseQueue(database: app.db, now: { 161 }).prepareNext()
            #expect(try await next.vote(day: 21001, candidate: 1, marker: "second") == .duplicate)
            let closed = try #require(try await next.read(day: 21000)?.poll)
            #expect(closed.report(at: 160)?.winner.id == 1)
            #expect(closed.report(at: 160)?.accepted == 1)
            #expect(closed.duplicates == 1)
        }
    }

    @Test func onlyExplicitlyDisabledVotingAllowsDirectSelection() async throws {
        try await withApp(configure: prepare) { app in
            try await seed(app.db, ids: [1])
            try await seed(app.db, day: 21001)
            let store = FluentConsultations(database: app.db, now: { 0 })
            await #expect(throws: ConsultationError.invalidSlate) { try await store.open(day: 21000, policy: .init()) }
            let single = try await store.open(day: 21000, policy: .init(enabled: "false"))
            #expect(single.report(at: 0)?.winner.id == 1)
            let disabled = try await store.open(day: 21001, policy: .init(enabled: "false"))
            #expect(disabled.report(at: 0)?.winner.id == 2)
            #expect(try await CivicChargeRecord.query(on: app.db).count() == 0)
        }
    }

    @Test func conflictingChargeRollsBackBothBallotAndSchedule() async throws {
        try await withApp(configure: prepare) { app in
            try await seed(app.db)
            let store = FluentConsultations(database: app.db, now: { 100 })
            try await FluentTreasury(database: app.db).post(
                .opening, for: Investigation.id(forConsultation: 21000), at: Date(timeIntervalSince1970: 1)
            )
            do {
                _ = try await store.open(day: 21000, policy: .init())
                Issue.record("Conflicting opening charge did not abort the transaction.")
            } catch {
                #expect((error as? any DatabaseError)?.isConstraintFailure == true)
            }
            #expect(try await store.latestPoll() == nil)
            #expect(try await ConsultationSchedule.query(on: app.db).count() == 0)
            #expect(try await CivicChargeRecord.query(on: app.db).count() == 1)
        }
    }

    @Test func concurrentSubmissionsCountOnce() async throws {
        try await withApp(configure: prepare) { app in
            try await seed(app.db)
            let store = FluentConsultations(database: app.db)
            _ = try await store.open(day: 21000, policy: .init())
            async let first = store.vote(day: 21000, candidate: 0, marker: "same")
            async let second = store.vote(day: 21000, candidate: 1, marker: "same")
            let outcomes = try await [first, second]
            #expect(outcomes.filter { $0 == .accepted }.count == 1)
            let poll = try await store.read(day: 21000)?.poll
            #expect(poll?.duplicates == 1)
            #expect(poll?.counts.values.reduce(0, +) == 1)
        }
    }

    @Test func onlyTheLiveIndexWatchesForAConfirmedBallotWithoutIssuingCredentials() async throws {
        try await withApp(configure: prepare) { app in
            let client = try app.testing()
            let availability = "/consultations/availability"
            let empty = try await client.sendRequest(.GET, "/consultations")
            #expect(empty.body.string.contains("No vote is currently open."))
            #expect(empty.body.string.contains("availability.js"))
            #expect(!empty.body.string.contains("data-last-closed-day"))
            #expect(empty.headers.first(name: "Set-Cookie") == nil)
            #expect(try await client.sendRequest(.GET, availability).status == .noContent)

            try await seed(app.db)
            let old = FluentConsultations(database: app.db, now: { 100 })
            _ = try await old.open(day: 21000, policy: .init(duration: "60"))
            let idle = try await client.sendRequest(.GET, "/consultations")
            #expect(idle.body.string.contains("data-awaiting-ballot"))
            #expect(idle.body.string.contains(#"data-availability-message data-last-closed-day="21000" hidden"#))
            #expect(idle.body.string.contains("Official count"))
            #expect(!idle.body.string.contains("Cast ballot"))
            #expect(idle.headers.first(name: "Content-Security-Policy")?.contains("connect-src 'self'") == true)
            let closed = try await client.sendRequest(.GET, availability)
            #expect(closed.status == .noContent)
            #expect(closed.headers.first(name: "Set-Cookie") == nil)
            #expect(closed.headers.first(name: "Cache-Control") == "no-store")

            try await seed(app.db, day: 21001)
            let store = FluentConsultations(database: app.db)
            _ = try await store.open(day: 21001, policy: .init())
            let notice = try await client.sendRequest(.GET, availability)
            #expect(notice.status == .ok)
            #expect(notice.headers.first(name: "Set-Cookie") == nil)
            #expect(notice.headers.first(name: "Cache-Control") == "no-store")
            #expect(notice.headers.first(name: "X-Robots-Tag") == "noindex")
            #expect(try notice.content.decode([String: Int].self) == ["day": 21001])
            let live = try await client.sendRequest(.GET, "/consultations")
            #expect(!live.body.string.contains("availability.js"))
            #expect(!live.body.string.contains("data-awaiting-ballot"))
            #expect(live.body.string.contains(#"src="/assets/consultations/clock.js?v=3""#))
            #expect(live.body.string.contains(#"name="returnTo" value="index""#))
            #expect(live.body.string.contains("Cast ballot"))
            #expect(live.headers.first(name: "Set-Cookie") != nil)
            for day in [21000, 21001] {
                let detail = try await client.sendRequest(.GET, "/consultations/\(day)")
                #expect(!detail.body.string.contains("data-awaiting-ballot"))
                #expect(!detail.body.string.contains("availability.js"))
                #expect(detail.body.string.contains("data-seconds=") == (day == 21001))
                #expect(!detail.body.string.contains("returnTo"))
            }
        }
    }

    @Test func publicBallotRequiresMatchingCookieAndForm() async throws {
        try await withApp(configure: prepare) { app in
            let client = try app.testing()
            let empty = try await client.sendRequest(.GET, "/consultations")
            #expect(empty.body.string.contains("No consultation"))
            try await seed(app.db)
            let row = try #require(try await TopicRecord.find(21000, on: app.db))
            row.edition.admissions = [
                1: SpecialAdmission(route: .appeal, screening: .inconclusive),
                2: SpecialAdmission(route: .recall(day: 20990, candidate: 0), screening: .unsearched)
            ]
            try await row.update(on: app.db)
            let store = FluentConsultations(database: app.db)
            _ = try await store.open(day: 21000, policy: .init())
            let response = try await client.sendRequest(.GET, "/consultations")
            let html = response.body.string
            #expect(response.status == .ok)
            #expect(html.contains("&lt;script&gt;"))
            #expect(html.contains("Admitted on appeal"))
            #expect(html.contains("Second and final candidacy · Consultation No. 20990"))
            #expect(!html.contains("secret query"))
            #expect(!html.contains("Official count"))
            #expect(!html.contains("report-details"))
            #expect(html.contains("Closing time ·"))
            #expect(html.contains("data-seconds="))
            #expect(!html.contains("Case status"))
            #expect(!html.contains("case-track"))
            #expect(!html.contains("Prior ministerial recommendation"))
            #expect(html.components(separatedBy: "type=\"radio\"").count == 4)
            #expect(html.contains("href=\"/legal#cookies\""))
            let formEnd = try #require(html.range(of: "</form>"))
            #expect(html[formEnd.upperBound...].contains("id=\"cookie-notice\""))
            let header = try #require(response.headers.first(name: "Set-Cookie"))
            #expect(header.lowercased().contains("samesite=lax"))
            #expect(html.contains("action=\"/consultations/21000/vote\""))
            let cookie = try #require(header.split(separator: ";").first)
            let token = try #require(html.components(separatedBy: "name=\"token\" value=\"").last?.split(separator: "\"").first)
            let path = "/consultations/21000/vote"
            func post(_ value: String, candidate: Int = 1, returnTo: String? = nil) async throws -> TestingHTTPResponse {
                let encoded = value.replacingOccurrences(of: "+", with: "%2B")
                let headers: HTTPHeaders = ["Cookie": String(cookie), "Content-Type": "application/x-www-form-urlencoded"]
                let destination = returnTo.map { "&returnTo=\($0)" } ?? ""
                return try await client.sendRequest(.POST, path, headers: headers,
                    body: ByteBuffer(string: "candidate=\(candidate)&token=\(encoded)\(destination)"))
            }
            let forged = try await client.sendRequest(.POST, path,
                headers: ["Cookie": String(cookie) + "x", "Content-Type": "application/x-www-form-urlencoded"],
                body: ByteBuffer(string: "candidate=1&token=\(token)"))
            #expect(forged.status == .forbidden)
            let crossSite = try await client.sendRequest(.POST, path,
                headers: ["Cookie": String(cookie), "Sec-Fetch-Site": "cross-site"])
            #expect(crossSite.status == .forbidden)
            #expect(try await post("forged").status == .forbidden)
            #expect(try await post(String(token), candidate: 77).status == .badRequest)
            let redirects: [(String?, String)] = [
                ("index", "/consultations"),
                (nil, "/consultations/21000"),
                ("https://example.org", "/consultations/21000")
            ]
            for (returnTo, expected) in redirects {
                let result = try await post(String(token), returnTo: returnTo)
                #expect(result.status == .seeOther)
                #expect(result.headers.first(name: "Location") == expected)
            }
            let receipt = try await client.sendRequest(.GET, "/consultations/21000", headers: ["Cookie": String(cookie)])
            #expect(receipt.body.string.contains("Ballot recorded"))
            #expect(receipt.body.string.contains("Admitted on appeal"))
            #expect(receipt.body.string.contains("Recalled from the National Reserve"))
            #expect(!receipt.body.string.contains("secret query"))
            let returning = try await client.sendRequest(.GET, "/consultations",
                headers: ["Cookie": String(cookie), "Sec-Fetch-Site": "cross-site"])
            #expect(returning.body.string.contains("Ballot recorded"))
            #expect(returning.headers.first(name: "Set-Cookie") == nil)
            let poll = try await store.read(day: 21000)?.poll
            #expect(poll?.invalid == 1 && poll?.duplicates == 2)
            #expect(poll?.counts.values.reduce(0, +) == 1)
        }
    }

    @Test func reportDistinguishesPendingFromActiveWorkWithoutDisclosingPrivateData() async throws {
        try await withApp(configure: prepare) { app in
            try await seed(app.db)
            let store = FluentConsultations(database: app.db, now: { 100 })
            _ = try await store.open(day: 21000, policy: .init(duration: "60"))
            _ = try await store.vote(day: 21000, candidate: 2, marker: "citizen")
            let client = try app.testing()
            let queued = try await client.sendRequest(.GET, "/consultations")
            #expect(queued.body.string.contains("Awaiting referral"))
            #expect(queued.body.string.contains(#"aria-current="step">Selection</li>"#))
            #expect(!queued.body.string.contains("Prior ministerial recommendation"))
            #expect(queued.body.string.contains("Opened ·"))
            #expect(queued.body.string.contains(">1970-01-01 00:02</time> (UTC)"))
            #expect(try await InvestigationRecord.query(on: app.db).count() == 0)

            let record = InvestigationRecord()
            record.id = Investigation.id(forConsultation: 21000)
            record.snapshot = .sample
            record.progress = .pending
            record.leaseToken = "private lease"
            record.leaseUntil = Date().timeIntervalSince1970 + 300
            try await record.create(on: app.db)
            let active = try await client.sendRequest(.GET, "/consultations/21000")
            #expect(active.body.string.contains("Under examination by the Directorate"))
            #expect(active.body.string.contains(#"aria-current="step">Referral</li>"#))
            #expect(!active.body.string.contains("private lease"))
            #expect(!active.body.string.contains(record.snapshot.question))
            #expect(!active.body.string.contains("Read decree"))
            record.leaseUntil = 0
            try await record.update(on: app.db)
            let pending = try await client.sendRequest(.GET, "/consultations")
            #expect(pending.body.string.contains("Examination adjourned pending the next sitting"))
            #expect(!pending.body.string.contains("Under examination"))
            #expect(try await ConsultationSchedule.find(21000, on: app.db)?.nextAttempt == 160)
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 0)
            #expect(try await PublishedDecreeRecord.query(on: app.db).count() == 0)

            // A historical poll with no referral or decree must not imply ongoing work.
            try await ConsultationSchedule.query(on: app.db).delete()
            let historical = try await client.sendRequest(.GET, "/consultations/21000")
            #expect(historical.status == .ok)
            #expect(historical.body.string.contains("Official count"))
            #expect(!historical.body.string.contains("Case status"))
            #expect(!historical.body.string.contains("case-track"))
        }
    }

    private func referredCase(on db: any Database, day: Int, now: Double) async throws -> InvestigationRecord {
        try await seed(db, day: day)
        let store = FluentConsultations(database: db, now: { now - 150 })
        _ = try await store.open(day: day, policy: .init(duration: "60"))
        let record = InvestigationRecord()
        record.id = Investigation.id(forConsultation: day)
        record.snapshot = .sample
        record.progress = .pending
        record.leaseToken = ""
        record.leaseUntil = 0
        try await record.create(on: db)
        return record
    }

    @Test func aPauseUsesOnlyTheLatestUnresolvedIncidentForThisCase() async throws {
        try await withApp(configure: prepare) { app in
            let day = 21000
            let now = Date().timeIntervalSince1970
            let record = try await referredCase(on: app.db, day: day, now: now)
            let id = try record.requireID()
            let reader = FluentConsultationCaseReader(database: app.db)
            let log = FluentInvestigationDiagnostics(database: app.db)
            try await updateBudget(on: app.db, timestamp: now - 80, .editorialCall(day: day))
            #expect(try await reader.status(for: day, at: now) == .referred(lastActivity: nil, pause: .nextSitting))
            try await updateBudget(on: app.db, timestamp: now - 70, .investigate(id: id, resource: .deliberation))
            await log.record(.init(stage: .validation, day: day, evidenceIssue: .repeatedQuery), error: InvestigationError.invalidPlan)
            await log.record(.init(stage: .quota, day: day + 1), error: ConnectorError.gatewayStatus(429))
            #expect(try await reader.status(for: day, at: now + 5) == .referred(lastActivity: .deliberation, pause: .duplicateSearch))
            let html = try await app.testing().sendRequest(.GET, "/consultations/21000").body.string
            #expect(html.contains(#"aria-current="step">Inquiry</li>"#))
            #expect(html.contains("case-minute"))
            #expect(!html.contains("repeatedQuery"))
            #expect(!html.contains("secret query"))
            #expect(!html.contains("invalidPlan"))

            await log.record(.init(stage: .validation, day: day, evidenceIssue: .reasonTooLong),
                             error: InvestigationError.invalidPlan)
            #expect(try await reader.status(for: day, at: now + 5) == .referred(lastActivity: .deliberation, pause: .proceduralReview))
            await log.record(.init(stage: .quota, day: day), error: ConnectorError.gatewayStatus(429))
            #expect(try await reader.status(for: day, at: now + 5) == .referred(lastActivity: .deliberation, pause: .rateLimit))
            record.leaseUntil = now + 60
            try await record.update(on: app.db)
            #expect(try await reader.status(for: day, at: now + 5) == .referred(lastActivity: .deliberation, pause: nil))
            try await updateBudget(on: app.db, timestamp: now + 10, .investigate(id: id, resource: .deliberation))
            #expect(try await reader.status(for: day, at: now + 61) == .referred(lastActivity: .deliberation, pause: .nextSitting))
        }
    }

    @Test func reviewClockRequiresAValidFutureAttempt() {
        func review(at time: Double) -> CaseProgressViewModel.Timing? {
            let state = ConsultationCaseStatus.referred(lastActivity: .search, pause: nil, nextReview: time)
            return CaseProgressViewModel(state, day: 21000, now: 100).timing
        }
        #expect(review(at: 100) == nil)
        #expect(review(at: .infinity) == nil)
        #expect(review(at: 101.5)?.at == 102)
    }

    @Test func onlyScheduledReviewsAndSealedDecreesHaveDeadlines() async throws {
        try await withApp(configure: prepare) { app in
            let start = Double(20_000 * 86_400)
            let day = Sitting(at: start).id
            let record = try await referredCase(on: app.db, day: day, now: start + 90)
            let schedule = try #require(try await ConsultationSchedule.find(day, on: app.db))
            schedule.nextAttempt = start + 300
            try await schedule.update(on: app.db)
            let reader = FluentConsultationCaseReader(database: app.db)
            func view(_ offset: Double) async throws -> CaseProgressViewModel {
                let state = try #require(try await reader.status(for: day, at: start + offset))
                return CaseProgressViewModel(state, day: day, now: start + offset)
            }
            let waiting = try await view(100)
            #expect(waiting.timing?.label == "Next review in")
            #expect(waiting.timing?.at == Int(start + 300))
            #expect(waiting.notes.count >= 2)
            record.leaseUntil = start + 370
            try await record.update(on: app.db)
            #expect(try await view(150).timing == nil)
            #expect(try await view(400).timing == nil)
            schedule.ready = true
            schedule.nextAttempt = start + 900
            try await schedule.update(on: app.db)
            let sealed = try await view(630)
            #expect(sealed.sealed && sealed.pending)
            #expect(sealed.timing?.label == "Scheduled publication in")
            #expect(sealed.timing?.at == Int(start + 900))
            #expect(sealed.notes.count >= 2)
            let late = try await view(905)
            #expect(late.timing?.elapsed == true && late.timing?.at == Int(start + 900))
            #expect(late.decreeLink == nil)
            #expect(!late.notes.contains { $0.contains("appointed hour") })
        }
    }

    @Test func sealedProgressFragmentReflectsPublicationWithoutReloadingTheBallot() async throws {
        try await withApp(configure: prepare) { app in
            let now = Date().timeIntervalSince1970
            let day = Sitting(at: now).id
            _ = try await referredCase(on: app.db, day: day, now: now)
            let schedule = try #require(try await ConsultationSchedule.find(day, on: app.db))
            schedule.ready = true
            schedule.nextAttempt = SittingClock(day).publication
            try await schedule.update(on: app.db)
            let path = "/consultations/\(day)/progress"
            let client = try app.testing()
            let waiting = try await client.sendRequest(.GET, path).body.string
            #expect(waiting.contains("data-sealed"))
            #expect(waiting.contains(#"role="timer""#))
            #expect(waiting.contains(#"data-at="\#(Int(SittingClock(day).publication))""#))
            #expect(waiting.contains(#"data-label=""#))
            #expect(waiting.contains("case-minute"))
            #expect(waiting.contains(#"data-record="File referred to the Directorate of Investigations""#))
            #expect(!waiting.contains("Examination concluded"))
            #expect(!waiting.contains("Read decree"))
            let decree = PublishedDecreeRecord()
            decree.reference = PublishedDecree.reference(for: day)
            decree.title = "Signed and sealed"
            try await decree.create(on: app.db)
            let done = try await client.sendRequest(.GET, path).body.string
            #expect(done.contains(#"aria-current="step">Decree</li>"#))
            #expect(done.contains(#"data-record="Examination concluded by the Directorate of Investigations""#))
            #expect(done.contains(#"data-record="Matter selected for examination">Selection</li>"#))
            #expect(done.contains(#"data-record="File referred to the Directorate of Investigations">Referral</li>"#))
            #expect(done.contains("Read decree"))
            #expect(!done.contains("case-clock") && !done.contains("data-pending"))
        }
    }

    @Test func aPausedCaseAndTheBoardShowTheSameFundedSitting() async throws {
        try await withApp(configure: prepare) { app in
            let midnight = Double(20_000 * 86_400)
            let day = Sitting(at: midnight).id
            _ = try await referredCase(on: app.db, day: day, now: midnight + 90)
            let incident = InvestigationIncidentRecord()
            incident.day = day
            incident.recordedAt = midnight + 300
            incident.stage = "reservation"
            incident.cause = "modelBudgetExceeded"
            incident.switchingModel = false
            try await incident.create(on: app.db)

            // The first two instalments have already been spent.
            let period = BudgetPeriod(Date(timeIntervalSince1970: midnight))
            let budget = ResearchBudgetRecord()
            budget.id = period.month
            budget.ledger = ResearchBudget(day: period.day, modelCallsToday: 20)
            try await budget.create(on: app.db)
            let cases = FluentConsultationCaseReader(database: app.db)
            let board = FluentSittingReader(database: app.db)
            for time in [midnight + 301, midnight + 900] {
                let status = try #require(try await cases.status(for: day, at: time))
                let progress = CaseProgressViewModel(status, day: day, now: time)
                let view = try await SittingViewModel(board.board(at: time))
                #expect(progress.notes.contains { $0.contains("00:30 UTC") })
                #expect(progress.timing?.at == Int(midnight + 1800))
                #expect(progress.timing?.elapsed == false)
                #expect(view.headline.contains("00:30 UTC"))
            }
            let resumed = try #require(try await cases.status(for: day, at: midnight + 1800))
            #expect(resumed == .referred(lastActivity: nil, pause: .nextSitting))
        }
    }

    @Test func theTreasuryConvoyRequiresAConfirmedDailyLimit() async throws {
        try await withApp(configure: prepare) { app in
            let day = 21000
            _ = try await referredCase(on: app.db, day: day, now: Date().timeIntervalSince1970)
            let reader = FluentConsultationCaseReader(database: app.db)
            let log = FluentInvestigationDiagnostics(database: app.db)
            await log.record(.init(stage: .reservation, day: day), error: InvestigationError.modelBudgetExceeded)
            let at = Date()
            let pending = ConsultationCaseStatus.referred(lastActivity: nil, pause: .nextSitting)
            #expect(try await reader.status(for: day, at: at.timeIntervalSince1970) == pending)
            let period = BudgetPeriod(at)
            let budget = ResearchBudgetRecord()
            budget.id = period.month
            budget.ledger = ResearchBudget(day: period.day, modelCallsToday: ResearchBudget.dailyModelCalls)
            try await budget.create(on: app.db)
            let status = try #require(try await reader.status(for: day, at: at.timeIntervalSince1970))
            #expect(status == .referred(lastActivity: nil, pause: .dailyAllowance))
            let view = CaseProgressViewModel(status, day: day, now: at.timeIntervalSince1970)
            #expect(view.status == "Deliberations suspended by the Treasury")
            #expect(view.notes.allSatisfy { $0.contains("midnight UTC") })
            #expect(view.timing?.at == (Int(at.timeIntervalSince1970) / 86_400 + 1) * 86_400)
            #expect(try await reader.status(for: day, at: at.timeIntervalSince1970 + 86_400) == pending)
        }
    }

    @Test func closedReportsCollapseOnlyTheDetailsBetweenCountAndRegister() async throws {
        try await withApp(configure: prepare) { app in
            for day in [1, 2] {
                var candidates = options
                if day == 2 { candidates[0].admission = .appeal }
                let record = ConsultationRecord()
                record.id = day
                record.poll = try Consultation(day: day, options: candidates, now: Double(day * 100), duration: 60)
                record.signingKey = Data(repeating: 0, count: 32)
                try await record.create(on: app.db)
            }
            let client = try app.testing()
            for path in ["/consultations", "/consultations/1"] {
                let html = try await client.sendRequest(.GET, path).body.string
                let start = try #require(html.range(of: #"<details class="report-details">"#))
                let end = try #require(html[start.upperBound...].range(of: "</details>"))
                let details = html[start.upperBound..<end.lowerBound]
                #expect(html[..<start.lowerBound].contains("</table>"))
                #expect(details.contains("<summary>Electoral integrity details</summary>"))
                #expect(details.contains("Admission of candidacies") == (path == "/consultations"))
                #expect(details.contains("Ballot reconciliation"))
                #expect(details.contains("Assessment of irregularities"))
                #expect(html[end.upperBound...].contains("<h2>Consultation register</h2>"))
            }
        }
    }

    @Test func reportAppearsAfterClosureWithoutWritingOnRead() async throws {
        try await withApp(configure: prepare) { app in
            try await seed(app.db)
            let store = FluentConsultations(database: app.db, now: { 100 })
            _ = try await store.open(day: 21000, policy: .init())
            _ = try await store.vote(day: 21000, candidate: 0, marker: "one")
            let page = try await app.testing().sendRequest(.GET, "/consultations/21000")
            #expect(page.body.string.contains("Electoral integrity report"))
            #expect(page.body.string.contains("Highest number of valid ballots"))
            #expect(page.body.string.contains("Prior ministerial recommendation — C"))
            #expect(page.body.string.contains("Awaiting referral to the Directorate of Investigations"))
            #expect(page.body.string.contains(">1970-01-02 00:01</time> (UTC)"))
            #expect(page.body.string.contains(">1970-01-01 00:01</time> (UTC)"))
            #expect(!page.body.string.contains("<form"))
            #expect(page.headers.first(name: "Set-Cookie") == nil)
        }
    }
}

extension ConsultationTests {
    @Test func rateLimitsApplyBeforeCountingAttempts() async {
        let throttle = SubmissionThrottle()
        for _ in 0..<5 { #expect(await throttle.allow("voter")) }
        #expect(await !throttle.allow("voter"))
        for index in 0..<295 { #expect(await throttle.allow("other-\(index)")) }
        #expect(await !throttle.allow("another"))
    }

    @Test func reopeningDatabasePreservesCredentialsAndDeadline() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("ballot.sqlite").path
        func prepareDatabase(_ app: Application) async throws {
            app.databases.use(.sqlite(.file(path)), as: .sqlite)
            registerMigrations(app)
            try await app.autoMigrate()
        }
        let cookie = try await withApp(configure: prepareDatabase) { app in
            try await seed(app.db)
            let store = FluentConsultations(database: app.db, now: { 10 })
            _ = try await store.open(day: 21000, policy: .init(duration: "60"))
            let snapshot = try #require(try await store.read(day: nil))
            let voter = BallotIdentity(snapshot: snapshot, secure: true, value: nil)
            _ = try await store.vote(day: 21000, candidate: 1, marker: voter.marker)
            return voter.cookie
        }
        try await withApp(configure: prepareDatabase) { app in
            let store = FluentConsultations(database: app.db, now: { 30 })
            let snapshot = try #require(try await store.read(day: nil))
            let voter = BallotIdentity(snapshot: snapshot, secure: true, value: cookie)
            #expect(voter.cookie == cookie)
            #expect(try await store.vote(day: 21000, candidate: 2, marker: voter.marker) == .duplicate)
            let after = try #require(try await store.read(day: nil))
            #expect(try await CommunicationRecord.query(on: app.db).count() == 0)
            #expect(after.poll.closes == 70)
            #expect(after.poll.report(at: 70)?.winner.id == 1)
            #expect(try await CivicChargeRecord.query(on: app.db).count() == 1)
        }
    }
}

extension ConsultationTests {
    @Test func archiveCardsShowTheClosedWinnerAndConcealLiveTallies() async throws {
        try await withApp(configure: prepare) { app in
            try await seed(app.db)
            try await seed(app.db, day: 21001)
            let earlier = FluentConsultations(database: app.db, now: { 100 })
            _ = try await earlier.open(day: 21000, policy: .init(duration: "60"))
            _ = try await earlier.vote(day: 21000, candidate: 0, marker: "one")
            let current = FluentConsultations(database: app.db)
            _ = try await current.open(day: 21001, policy: .init())
            _ = try await current.vote(day: 21001, candidate: 2, marker: "two")
            _ = try await current.vote(day: 21001, candidate: 2, marker: "three")
            let client = try app.testing()
            let live = try await client.sendRequest(.GET, "/consultations")
            let index = live.body.string
            #expect(index.contains(#"href="/assets/consultations/progress.css?v=3""#))
            #expect(index.contains(#"src="/assets/consultations/progress.js""#))
            #expect(index.contains(#"data-case-day="21000""#))
            #expect(live.headers.first(name: "Content-Security-Policy")?.contains("connect-src 'self'") == true)
            for path in ["21001", "99999", "bad"] {
                let unavailable = try await client.sendRequest(.GET, "/consultations/\(path)/progress")
                #expect(unavailable.status == .notFound)
            }
            let fragment = try await client.sendRequest(.GET, "/consultations/21000/progress")
            #expect(fragment.status == .ok)
            #expect(fragment.headers.first(name: .cacheControl) == "no-store")
            #expect(fragment.headers.first(name: "X-Robots-Tag") == "noindex")
            #expect(fragment.body.string.contains("data-pending"))
            #expect(fragment.headers.first(name: .setCookie) == nil)
            #expect(fragment.body.string.contains(#"aria-current="step">Selection</li>"#))
            #expect(!fragment.body.string.contains("<form"))
            #expect(!fragment.body.string.contains("secret query"))
            #expect(index.contains("Selected matter · Consultation No. 21000"))
            #expect(index.contains(#"class="matter">A &lt;script&gt;"#))
            #expect(index.contains(#"aria-current="step">Selection</li>"#))
            let featured = try #require(index.components(separatedBy: "</aside>").first)
            #expect(!featured.contains("View report"))
            #expect(!featured.contains(#"href="/consultations/21000""#))
            #expect(!index.contains("2 valid ballots"))
            #expect(index.contains(#"action="/consultations/21001/vote""#))
            #expect(!index.contains(#"action="/consultations/21000/vote""#))
            let detail = try await client.sendRequest(.GET, "/consultations/21001")
            let html = detail.body.string
            #expect(!html.contains("latest-case"))
            #expect(html.contains(#"class="register-card" href="/consultations/21000""#))
            #expect(html.contains(#"class="card-title">A &lt;script&gt;"#))
            #expect(html.contains("1 valid ballot"))
            #expect(html.contains(#"class="card-date">Closed · <time"#))
            #expect(html.contains("View report"))
            #expect(html.contains(#"rel="canonical" href="\#(PublicOrigin.configured?.value ?? "")/consultations/21001""#))
            #expect(!html.contains(#"class="register-card" href="/consultations/21001""#))
            let report = try await client.sendRequest(.GET, "/consultations/21000")
            let card = try #require(report.body.string.components(separatedBy: "class=\"register-card\"").last)
            #expect(card.contains("Voting open"))
            #expect(card.contains(#"class="card-date">Closes · <time"#))
            #expect(card.contains("View ballot"))
            #expect(!card.contains("2 valid ballots"))
            #expect(!card.contains("secret query"))
            #expect(!card.contains(#"class="card-title">C 21001<"#))
            #expect(!report.body.string.contains("<script>"))
            #expect(report.body.string.contains("progress.css"))
            #expect(!report.body.string.contains("latest-case"))

            let decree = PublishedDecreeRecord()
            decree.reference = PublishedDecree.reference(for: 21000)
            decree.title = "Concerning the selection"
            try await decree.create(on: app.db)
            let publishedPage = try await client.sendRequest(.GET, "/consultations")
            let published = publishedPage.body.string
            #expect(publishedPage.headers.first(name: "Content-Security-Policy")?.contains("connect-src") == false)
            #expect(published.contains(#"aria-current="step">Decree</li>"#))
            #expect(published.contains("Read decree MUA-DEC-21000"))
            #expect(!published.contains("progress.js"))
            let update = try await client.sendRequest(.GET, "/consultations/21000/progress")
            #expect(update.body.string.contains("Read decree MUA-DEC-21000"))
            #expect(!update.body.string.contains("case-minute"))
            #expect(!update.body.string.contains("data-pending"))
            #expect(published.contains("href=\"/decrees/\(try decree.requireID())\""))
            #expect(published.contains(#"action="/consultations/21001/vote""#))
        }
    }
}
