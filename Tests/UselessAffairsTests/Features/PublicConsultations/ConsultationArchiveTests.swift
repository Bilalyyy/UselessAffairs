import Fluent
import Foundation
import Testing
import VaporTesting
@testable import UselessAffairs

struct ConsultationArchiveTests {
    private func prepare(_ app: Application) async throws {
        try await configure(app)
        try await app.autoMigrate()
    }

    private func ballots(_ days: ClosedRange<Int>, on db: any Database, lastOpen: Bool = false) async throws {
        for day in days {
            let live = lastOpen && day == days.upperBound
            let options = (1...3).map { BallotOption(id: $0, question: "Motion \(day)-\($0)") }
            let start = live ? Date().timeIntervalSince1970 - 5 : Double(day * 100)
            let row = ConsultationRecord()
            row.id = day
            row.poll = try Consultation(day: day, options: options, now: start, duration: live ? 3600 : 60)
            if live { _ = try row.poll.cast(2, duplicate: false, at: start + 1) }
            row.signingKey = Data(repeating: 1, count: 32)
            try await row.create(on: db)
            try await ConsultationSchedule.enqueue(row.poll, on: db)
        }
    }

    private func cards(_ html: String) -> [Int] {
        html.components(separatedBy: #"class="register-card" href="/consultations/"#).dropFirst()
            .compactMap { Int($0.prefix(while: \.isNumber)) }
    }

    @Test func everyBallotRemainsReachablePastThePreviousThirtyCardLimit() async throws {
        try await withApp(configure: prepare) { app in
            try await ballots(1...37, on: app.db)
            let client = try app.testing()
            var seen: [Int] = []
            for page in 1...8 {
                let path = page == 1 ? "/consultations" : "/consultations?page=\(page)&through=36"
                let response = try await client.sendRequest(.GET, path)
                let html = response.body.string
                #expect(response.status == .ok)
                #expect(response.headers.first(name: .setCookie) == nil)
                #expect(html.contains("Page \(page) of 8"))
                #expect(html.contains(#"rel="prev""#) == (page > 1))
                #expect(html.contains(#"rel="next""#) == (page < 8))
                #expect(cards(html).count == (page == 8 ? 1 : 5))
                seen += cards(html)
            }
            #expect(seen == Array((1...36).reversed()))
        }
    }

    @Test func aNewBallotUpdatesTheFeaturedCaseWithoutShiftingTheArchive() async throws {
        try await withApp(configure: prepare) { app in
            try await ballots(1...12, on: app.db)
            let client = try app.testing()
            let first = try await client.sendRequest(.GET, "/consultations").body.string
            #expect(cards(first) == [11, 10, 9, 8, 7])
            #expect(first.contains(#"href="/consultations?page=2&amp;through=11#consultation-register""#))

            try await ballots(13...14, on: app.db, lastOpen: true)
            let page = try await client.sendRequest(.GET, "/consultations?page=2&through=11")
            let html = page.body.string
            #expect(cards(html) == [6, 5, 4, 3, 2])
            #expect(html.contains(#"data-case-day="13""#))
            #expect(html.contains("Selected matter · Consultation No. 13"))
            #expect(html.contains(#"action="/consultations/14/vote""#))
            #expect(!html.contains("1 valid ballot"))
            #expect(html.contains(#"href="/consultations?page=1&amp;through=11#consultation-register""#))
            #expect(html.contains(#"href="/consultations?page=3&amp;through=11#consultation-register""#))
            #expect(html.contains(#"rel="canonical" href="\#(PublicOrigin.configured?.value ?? "")/consultations?page=2""#))
            let back = try await client.sendRequest(.GET, "/consultations?page=1&through=11").body.string
            #expect(cards(back) == cards(first))
            #expect(back.contains(#"href="/consultations#consultation-register">Latest consultations"#))
            let latest = try await client.sendRequest(.GET, "/consultations").body.string
            #expect(cards(latest) == [12, 11, 10, 9, 8])
            #expect(latest.contains("data-case-day=\"13\""))
            #expect(!latest.contains("Latest consultations"))
        }
    }

    @Test func reportLinksKeepTheCurrentReportAndExcludeItBeforeCounting() async throws {
        try await withApp(configure: prepare) { app in
            try await ballots(1...11, on: app.db, lastOpen: true)
            let client = try app.testing()
            let first = try await client.sendRequest(.GET, "/consultations/3")
            #expect(first.headers.first(name: .setCookie) == nil)
            let html = first.body.string
            #expect(cards(html) == [11, 10, 9, 8, 7])
            #expect(html.contains("Voting open") && !html.contains("Motion 11-2") && !html.contains("1 valid ballot"))
            #expect(html.contains(#"href="/consultations/3?page=2&amp;through=11#consultation-register""#))
            let last = try await client.sendRequest(.GET, "/consultations/3?page=2&through=11").body.string
            #expect(cards(last) == [6, 5, 4, 2, 1])
            #expect(last.contains("Page 2 of 2") && last.contains("data-case-day=\"3\""))
            #expect(last.contains(#"href="/consultations/3?page=1&amp;through=11#consultation-register""#))
            #expect(!last.contains(#"rel="next""#))
        }
    }

    @Test func browsingOlderPagesKeepsTheReceiptForTheOpenBallot() async throws {
        try await withApp(configure: prepare) { app in
            try await ballots(1...13, on: app.db, lastOpen: true)
            let store = FluentConsultations(database: app.db)
            let snapshot = try #require(try await store.read(day: 13))
            let voter = BallotIdentity(snapshot: snapshot, secure: false, value: nil)
            let result = try await store.vote(day: 13, candidate: 1, marker: voter.marker)
            #expect(result == .accepted)

            let client = try app.testing()
            for path in ["/consultations?page=2&through=11", "/consultations/13?page=2&through=12"] {
                let receipt = try await client.sendRequest(.GET, path, headers: ["Cookie": "\(voter.name)=\(voter.cookie)"])
                let html = receipt.body.string
                #expect(receipt.status == .ok && receipt.headers.first(name: .setCookie) == nil)
                #expect(html.contains("Ballot recorded") && html.contains("Page 2 of 3"))
                #expect(!html.contains("Cast ballot") && !html.contains("2 valid ballots"))
                let visitor = try await client.sendRequest(.GET, path)
                #expect(visitor.body.string.contains(#"action="/consultations/13/vote""#))
                #expect(!visitor.body.string.contains("Ballot recorded"))
            }
            #expect(try await ParticipationRecord.query(on: app.db).count() == 1)
        }
    }

    @Test func emptySingleAndInvalidPages() async throws {
        try await withApp(configure: prepare) { app in
            let client = try app.testing()
            let empty = try await client.sendRequest(.GET, "/consultations")
            #expect(empty.status == .ok && !empty.body.string.contains("Consultation pages"))
            #expect(try await client.sendRequest(.GET, "/consultations?page=2").status == .notFound)
            try await ballots(1...5, on: app.db)
            try await ballots(9...9, on: app.db)
            let single = try await client.sendRequest(.GET, "/consultations").body.string
            #expect(cards(single) == [5, 4, 3, 2, 1])
            #expect(!single.contains("Consultation pages"))
            for path in ["/consultations", "/consultations/9"] {
                for query in [
                    "page=0", "page=-1", "page=abc", "page=", "page=\(Int.max)0", "through=0", "through=no",
                    "page=1&extra=" + String(repeating: "a", count: 1024)
                ] {
                    #expect(try await client.sendRequest(.GET, "\(path)?\(query)").status == .badRequest)
                }
                for query in ["page=2", "page=\(Int.max)", "through=7", "through=9", "through=10"] {
                    #expect(try await client.sendRequest(.GET, "\(path)?\(query)").status == .notFound)
                }
            }
        }
    }
}
