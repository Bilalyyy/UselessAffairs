import Fluent
import Foundation
import Testing
import VaporTesting
@testable import UselessAffairs

struct SittingBoardTests {
    private func prepare(_ app: Application) async throws {
        try await configure(app, policy: ConsultationPolicy(schedule: .sessions))
        try await app.autoMigrate()
    }

    @Test func sittingAssetsRevalidateBeforeReuse() async throws {
        try await withApp(configure: prepare) { app in
            let client = try app.testing()
            for path in ["shared/site.css", "sittings/board.css", "sittings/live.js"] {
                let url = "/assets/\(path)?v=2"
                let asset = try await client.sendRequest(.GET, url)
                #expect(asset.status == .ok)
                #expect(asset.headers.first(name: .cacheControl) == "no-cache")
                let tag = try #require(asset.headers.first(name: .eTag))
                let cached = try await client.sendRequest(.GET, url, headers: ["If-None-Match": tag])
                #expect(cached.status == .notModified)
            }
        }
    }

    @Test func boardUsesConfirmedBusinessAndKeepsVotesPrivate() async throws {
        try await withApp(configure: prepare) { app in
            let time = Date().timeIntervalSince1970
            let slot = Sitting(at: time).next
            let options = (0..<3).map { BallotOption(id: $0, question: "Unannounced winner number \($0)?") }
            var poll = try Consultation(day: slot.id, options: options, now: time - 60, closingAt: slot.start)
            _ = try poll.cast(2, duplicate: false, at: time - 10)
            let ballot = ConsultationRecord()
            ballot.id = slot.id
            ballot.poll = poll
            ballot.signingKey = Data("test-marker".utf8)
            try await ballot.create(on: app.db)
            try await ConsultationSchedule.enqueue(poll, on: app.db)
            let reader = FluentSittingReader(database: app.db)
            let live = try await reader.board(at: time)
            #expect(live.inSession.isEmpty)
            #expect(live.upcoming.first?.state == .voting)
            #expect(!live.upcoming.contains { $0.question.contains("Unannounced") })
            let closed = try await reader.board(at: slot.start)
            #expect(closed.inSession.first?.question == options[2].question)
            #expect(!SittingViewModel(closed).delayed)
            let late = try await reader.board(at: slot.next.start)
            #expect(SittingViewModel(late).delayed)

            let client = try app.testing()
            let board = try await client.sendRequest(.GET, "/sittings")
            #expect(board.status == .ok)
            #expect(board.body.string.contains("Forthcoming sittings"))
            #expect(board.body.string.contains("data-countdown"))
            #expect(board.body.string.contains(#"href="/sittings" aria-current="page">Sittings</a>"#))
            let home = try await client.sendRequest(.GET, "/").body.string
            #expect(home.contains(#"href="/sittings">Sittings</a>"#))
            #expect(home.contains(#"href="/" aria-current="page""#))
            let fragment = try await client.sendRequest(.GET, "/sittings/live")
            #expect(fragment.headers.first(name: .cacheControl) == "no-store")
            #expect(fragment.headers.first(name: "X-Robots-Tag") == "noindex")
            #expect(!fragment.body.string.contains("test-marker"))
            #expect(!fragment.body.string.contains("<form"))
            #expect(try await InvestigationRecord.query(on: app.db).count() == 0)
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 0)
        }
    }

    @Test func ordersStaySealedAcrossWakesAndPublishExactlyOnce() async throws {
        try await withApp(configure: prepare) { app in
            let hour = Double(20_000 * 86_400)
            let entry = PublishedDecreeRecord()
            entry.title = "Can a shadow be taxed?"
            entry.reference = "MUA-DEC-42"
            entry.content = try ReviewTests.decree()
            try await entry.create(on: app.db)
            let register = FluentCitizenRegister(database: app.db, now: { hour })
            let ticket = try await register.file(.clarification, publicationID: 1)
            let start = Sitting.start(of: ticket.bookedFor)
            let agenda = FluentSessionAgenda(database: app.db, now: { start })
            _ = try await agenda.callNext()
            let docket = FluentCitizenRegister(database: app.db, now: { start + 300 })
            let brief = try #require(try await docket.next())
            try #require(try await docket.reserve(brief))
            try #require(try await docket.finish(brief, answer: ReviewTests.clarification, publishAt: start + 900))
            let reader = FluentSittingReader(database: app.db)
            let before = try await reader.board(at: start + 899)
            #expect(before.inSession.first?.state == .sealed)
            #expect(before.inSession.first?.procedure == .clarification)
            #expect(before.decisions.count == 1)
            let late = FluentCitizenRegister(database: app.db, now: { start + 1200 })
            #expect(try await late.next() == nil)
            let client = try app.testing()
            let html = try await client.sendRequest(.GET, "/decrees/1").body.string
            #expect(!html.contains(ReviewTests.clarification.decision))
            #expect(html.contains("sittings/live.js"))
            let pending = try await client.sendRequest(.GET, "/decrees").body.string
            #expect(pending.contains("Clarification pending"))
            #expect(pending.contains("/decrees/1#clarification"))
            let restart = FluentSessionAgenda(database: app.db, now: { start + 1200 })
            async let first: Void = restart.releaseOrders()
            async let second: Void = restart.releaseOrders()
            _ = try await (first, second)
            let after = try await reader.board(at: start + 1200)
            #expect(after.inSession.isEmpty)
            #expect(after.decisions.filter { $0.procedure == .clarification }.count == 1)
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 1)
            let page = try await client.sendRequest(.GET, "/sittings/live").body.string
            #expect(page.contains("/decrees/1#clarification"))
            let published = try await client.sendRequest(.GET, "/decrees").body.string
            #expect(!published.contains("Clarification pending"))
            #expect(published.contains("/decrees/1#clarification"))
        }
    }

    @Test func dailyPagesDoNotAdvertiseQuarterHourBusiness() async throws {
        try await withApp(configure: { app in
            try await configure(app)
            try await app.autoMigrate()
        }) { app in
            let client = try app.testing()
            #expect(try await client.sendRequest(.GET, "/sittings").status == .notFound)
            let home = try await client.sendRequest(.GET, "/").body.string
            #expect(!home.contains("sittings/live.js") && !home.contains(#"href="/sittings""#))
            #expect(home.contains(#"href="/decrees">Decrees</a>"#))
        }
    }
}
