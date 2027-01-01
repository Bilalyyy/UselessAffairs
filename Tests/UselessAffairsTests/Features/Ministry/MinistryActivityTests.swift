import Fluent
import Foundation
import Testing
import VaporTesting
@testable import UselessAffairs

struct MinistryActivityTests {
    private let start = Double(20_000 * 86_400)
    private var sitting: Sitting { Sitting(at: start) }

    private func prepare(_ app: Application) async throws {
        try await configure(app, policy: ConsultationPolicy(schedule: .sessions))
        try await app.autoMigrate()
    }

    private func ballot(_ app: Application, closes: Double, question: String) async throws {
        let row = ConsultationRecord()
        let day = Sitting(at: closes).id
        row.id = day
        row.signingKey = Data(repeating: 0, count: 32)
        row.poll = try Consultation(day: day, options: [
            .init(id: 1, question: question), .init(id: 2, question: "Must a teaspoon stir?"),
            .init(id: 3, question: "Is the last step a floor?")
        ], now: closes - 900, duration: 900)
        try await row.create(on: app.db)
        try await ConsultationSchedule.enqueue(row.poll, on: app.db)
    }

    private func home(_ app: Application, at time: Double, access: GalleryAccess?,
                      player: Bool = true) -> MinistryViewController {
        let ministry = ReadMinistry(decrees: FluentPublishedDecreeReader(database: app.db),
                                    ballots: FluentClosedBallotReader(database: app.db),
                                    treasury: FluentTreasury(database: app.db))
        let archive = ReplayLinks(reader: FluentParliament(database: app.db), playerInstalled: player)
        return MinistryViewController(ministry: ministry, replays: archive, sittings: FluentSittingReader(database: app.db),
                                      galleryAccess: { _, _ in access }, now: { Date(timeIntervalSince1970: time) })
    }

    @Test func separatesTheCurrentHearingTheOpenBallotAndThePublishedCase() async throws {
        try await withApp(configure: prepare) { app in
            let decree = PublishedDecreeRecord()
            decree.title = "Can a shadow be taxed?"
            decree.reference = "MUA-DEC-42"
            decree.content = try ReviewTests.decree()
            try await decree.create(on: app.db)
            let question = "Does a person waiting alone constitute a queue?"
            try await ballot(app, closes: start, question: question)
            let candidate = "Can a lost sock apply for reinstatement?"
            try await ballot(app, closes: start + 900, question: candidate)
            try app.grouped("live").register(collection: home(app, at: start + 450, access: .live))
            try app.grouped("after").register(collection: home(app, at: start + 900, access: nil))
            let client = try app.testing()
            let page = try await client.sendRequest(.GET, "/live")
            let fragment = try await client.sendRequest(.GET, "/live/ministry/activity")
            for response in [page, fragment] {
                let html = response.body.string
                #expect(response.status == .ok)
                #expect(response.headers.first(name: .cacheControl) == "no-store")
                #expect(response.headers.first(name: .setCookie) == nil)
                #expect(html.contains("id=\"ministry-activity\""))
                #expect(html.contains(question) && html.contains(decree.title))
                #expect(html.contains("href=\"/parliament/\(sitting.id)/gallery\""))
                #expect(html.contains("Attend the sitting") && html.contains("<strong>Live</strong>"))
                #expect(html.contains("href=\"/consultations/\(sitting.id)\""))
                #expect(html.contains("href=\"/consultations/\(sitting.next.id)\">Vote now"))
                #expect(html.contains("href=\"/decrees/1\">Read the decree"))
                #expect(!html.contains(candidate) && !html.contains("<form"))
            }
            #expect(page.body.string.contains("Appointments and public mandate"))
            #expect(page.body.string.contains("Parliamentary debate · Live"))
            #expect(page.body.string.contains("data-refresh-at=\"\(Int(start + 465))\""))
            #expect(fragment.headers.first(name: "X-Robots-Tag") == "noindex")
            #expect(!fragment.body.string.contains("<script") && !fragment.body.string.contains("Appointments and public mandate"))
            let closed = try await client.sendRequest(.GET, "/after/ministry/activity").body.string
            #expect(closed.contains(candidate) && closed.contains("No vote is currently open"))
            #expect(closed.contains("data-headline=\"Ordinary proceedings · Awaiting call\""))
            #expect(!closed.contains("Vote now") && !closed.contains("Attend the sitting"))
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 0)
            #expect(try await InvestigationRecord.query(on: app.db).count() == 0)
        }
    }

    @Test func admissionFollowsThePublicClockAndPlayerAvailability() async throws {
        try await withApp(configure: prepare) { app in
            try await ballot(app, closes: start, question: "Does a queue need a second person?")
            let opens = start + 285
            let states: [(String, GalleryAccess, Bool, String)] = [
                ("early", .scheduled(opensAt: opens), true, "Gallery opens at"),
                ("doors", .open, true, "Enter the public gallery"),
                ("replay", .adjourned, true, "Watch the replay"),
                ("minutes", .live, false, "Follow the written record"),
                ("cancelled", .closed(.time), true, "Follow the case")
            ]
            let client = try app.testing()
            for (name, access, player, label) in states {
                let time = name == "early" ? opens - 5 : opens + 100
                try app.grouped(.constant(name)).register(collection: home(app, at: time, access: access, player: player))
                let html = try await client.sendRequest(.GET, "/\(name)/ministry/activity").body.string
                #expect(html.contains(label))
                #expect(html.contains("/gallery\"") == (name == "doors" || name == "replay"))
                if name == "early" { #expect(html.contains("data-refresh-at=\"\(Int(opens))\"")) }
                if name == "minutes" { #expect(html.contains("href=\"/parliament/\(sitting.id)\"")) }
            }
        }
    }

    @Test func unavailableGalleryLeavesTheBallotAndCaseAccessible() async throws {
        try await withApp(configure: prepare) { app in
            try await ballot(app, closes: start, question: "Is the pavement at rest?")
            try await ballot(app, closes: start + 900, question: "Can a doorway be late?")
            var controller = home(app, at: start + 450, access: nil)
            controller.galleryAccess = { _, _ in throw Abort(.serviceUnavailable) }
            try app.grouped("absent").register(collection: controller)
            let client = try app.testing()
            let fragment = try await client.sendRequest(.GET, "/absent/ministry/activity")
            #expect(fragment.status == .ok)
            let html = fragment.body.string
            #expect(html.contains("Vote now") && html.contains("Follow the case"))
            #expect(!html.contains("href=\"/parliament/"))
        }
    }

    private struct UnavailableBoard: SittingReader {
        func board(at time: TimeInterval) async throws -> SittingBoard {
            throw Abort(.serviceUnavailable)
        }
    }

    @Test func anUnavailableBoardPreservesTheDirectoryAndDoesNotReplaceAnOpenPage() async throws {
        try await withApp(configure: prepare) { app in
            var controller = home(app, at: start, access: nil)
            controller.sittings = UnavailableBoard()
            try app.grouped("offline").register(collection: controller)
            let client = try app.testing()
            let page = try await client.sendRequest(.GET, "/offline")
            #expect(page.status == .ok)
            #expect(page.body.string.contains("Appointments and public mandate"))
            #expect(page.body.string.contains("The Clerk is checking"))
            #expect(!page.body.string.contains("Vote now"))
            let fragment = try await client.sendRequest(.GET, "/offline/ministry/activity")
            #expect(fragment.status == .serviceUnavailable)
        }
    }

    @Test func privateReviewsAndBookingsDoNotBecomeVotesOrDebates() {
        let board = SittingBoard(time: start + 1, deliberationsSuspendedUntil: sitting.next, entries: [
            .init(date: start - 900, procedure: .ordinary, question: "Late", state: .retry, consultation: sitting.id - 1),
            .init(date: start, procedure: .appeal, question: "Pending", state: .sealed, publication: 12),
            .init(date: start + 900, procedure: .ordinary, question: "Provisional", state: .provisional)
        ], decisions: [
            .init(date: start, procedure: .exOfficio, question: "An issued order", state: .issued, publication: 3, revision: 2)
        ])
        let model = MinistryActivityViewModel(board, current: board.featuredSitting, gallery: nil)
        #expect(model.current?.path == "/decrees/12#appeal")
        #expect(model.current?.status == "Awaiting publication")
        #expect(model.order?.path == "/decrees/3#ex-officio-2")
        #expect(model.suspended && model.ballot == nil && model.gallery == nil)
    }
}
