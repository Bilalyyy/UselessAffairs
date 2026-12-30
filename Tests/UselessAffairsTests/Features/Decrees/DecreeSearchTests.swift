import Fluent
import Foundation
import Testing
import VaporTesting
@testable import UselessAffairs

struct DecreeSearchTests {
    private func prepare(_ app: Application) async throws {
        try await configure(app)
        try await app.autoMigrate()
    }

    private func publish(_ number: Int, _ title: String, content: Decree? = nil, on db: any Database) async throws {
        let record = PublishedDecreeRecord()
        record.reference = PublishedDecree.reference(for: number)
        record.title = title
        record.content = content
        try await record.create(on: db)
    }

    @Test func formSubmitsOnlyTheQueryAndBlankSearchRestoresTheRegister() async throws {
        try await withApp(configure: prepare) { app in
            try await publish(1, "An ordinary lift", on: app.db)
            let client = try app.testing()
            for path in ["/decrees", "/decrees?q=", "/decrees?q=++%20"] {
                let response = try await client.sendRequest(.GET, path)
                #expect(response.status == .ok)
                let html = response.body.string
                #expect(html.contains(#"role="search" method="get" action="/decrees""#))
                #expect(html.contains(#"type="search" name="q" value="" maxlength="100""#))
                #expect(html.contains(#"<button type="submit">Search</button>"#))
                #expect(html.contains("Latest publications"))
                #expect(html.contains("An ordinary lift"))
                #expect(!html.contains("Clear search"))
                #expect(response.headers.first(name: "X-Robots-Tag") == nil)
            }
        }
    }

    @Test func searchMatchesOnlyPublicTextAndKeepsReferencesIntact() async throws {
        try await withApp(configure: prepare) { app in
            let snapshot = """
                {"day":1,"issuedAt":0,"outcome":"ruling","decision":"Passengers are in transit.",
                 "reason":"Punctuality matters.","reply":"The objection is premature.",
                 "debate":{"thesis":"Pressing the button counts.","antithesis":"Nobody has moved."},
                 "sources":["https://example.org/unlisted"],"fictionalExhibit":"A missing suitcase"}
                """
            let content = try JSONDecoder().decode(Decree.self, from: Data(snapshot.utf8))
            try await publish(1, "Waiting for the café lift", content: content, on: app.db)
            try await publish(11, "A different archive entry", content: content, on: app.db)
            let client = try app.testing()
            for query in ["mua-dec-1", "CAFE+lif", "transit+waiting", "punctual", "premature", "button", "moved", "suitcase"] {
                let result = try await client.sendRequest(.GET, "/decrees?q=\(query)")
                #expect(result.status == .ok)
                #expect(result.body.string.contains(#"id="MUA-DEC-1""#), "\(query)")
                #expect(!result.body.string.contains(#"id="MUA-DEC-11""#), "\(query)")
            }
            for query in ["unlisted", "issuedAt", "lift+different", "lift+OR+different", "%25_*", "%22"] {
                let result = try await client.sendRequest(.GET, "/decrees?q=\(query)")
                #expect(result.status == .ok)
                #expect(result.body.string.contains("No decrees match your search."), "\(query)")
                #expect(!result.body.string.contains("No decrees have been published."))
                #expect(!result.body.string.contains("Decree pages"))
            }
        }
    }

    @Test func paginationAppliesTheFilterBeforeCountingAndPreservesTheEncodedQuery() async throws {
        try await withApp(configure: prepare) { app in
            for number in 1...12 {
                try await publish(number, number.isMultiple(of: 2) ? "Tea & coffee" : "Other business", on: app.db)
            }
            let client = try app.testing()
            let first = try await client.sendRequest(.GET, "/decrees?q=++tea+%26++coffee%2B+")
            let html = first.body.string
            #expect(first.status == .ok)
            #expect(html.contains(#"value="tea &amp; coffee+""#))
            #expect(html.contains("Search results (6)"))
            #expect(html.contains("Page 1 of 2"))
            #expect(html.contains(#"href="/decrees">Clear search"#))
            #expect(html.contains(#"href="/decrees?page=2&amp;through=12&amp;q=tea%20%26%20coffee%2B""#))
            #expect(!html.contains(#"id="MUA-DEC-2""#))
            #expect(!html.contains("Other business"))

            try await publish(13, "Tea and coffee for everyone", on: app.db)
            let second = try await client.sendRequest(.GET, "/decrees?page=2&through=12&q=tea%20%26%20coffee%2B")
            #expect(second.status == .ok)
            #expect(second.body.string.contains("Search results (6)"))
            #expect(second.body.string.contains(#"id="MUA-DEC-2""#))
            #expect(second.body.string.contains(#"href="/decrees?page=1&amp;through=12&amp;q=tea%20%26%20coffee%2B""#))
            let missing = try await client.sendRequest(.GET, "/decrees?q=tea&page=3")
            #expect(missing.status == .notFound)
        }
    }

    @Test func inputIsBoundedAndEscapedInTheForm() async throws {
        try await withApp(configure: prepare) { app in
            try await publish(1, "An ordinary lift", on: app.db)
            let client = try app.testing()
            for query in [
                "%00", "lift%0D%0A", String(repeating: "a", count: 101),
                "lift&x=" + String(repeating: "a", count: 1024)
            ] {
                let response = try await client.sendRequest(.GET, "/decrees?q=\(query)")
                #expect(response.status == .badRequest)
            }
            let result = try await client.sendRequest(.GET, "/decrees?q=%22%3E%3Cscript%3E%26")
            #expect(result.status == .ok)
            #expect(result.body.string.contains(#"value="&quot;&gt;&lt;script&gt;&amp;""#))
            #expect(!result.body.string.contains("<script>"))
            #expect(result.headers.first(name: "X-Robots-Tag") == "noindex")
            #expect(result.headers.first(name: "Referrer-Policy") == "no-referrer")
        }
    }

    @Test func failedSearchesOmitTheQueryFromTheURLLoggedByVapor() async throws {
        try await withApp(configure: prepare) { app in
            let request = Request(application: app, url: "/decrees?q=lift&page=2", on: app.eventLoopGroup.next())
            let response = try await app.responder.respond(to: request).get()
            #expect(response.status == .notFound)
            #expect(request.url.string == "/decrees")
        }
    }

    @Test func anonymousReadsAreLimitedWithoutSharingAFiveAttemptMarker() async {
        let throttle = SubmissionThrottle()
        for _ in 0..<300 { #expect(await throttle.allow(nil)) }
        #expect(await !throttle.allow(nil))
    }

    @Test func migrationBackfillsExistingTitlesAndTracksSubsequentChanges() async throws {
        try await withApp(configure: prepare) { app in
            let migration = CreateDecreeSearch()
            try await migration.revert(on: app.db)
            try await publish(1, "An archived matter", on: app.db)
            try await migration.prepare(on: app.db)
            let register = ReadDecreeRegister(
                reader: FluentPublishedDecreeReader(database: app.db), treasury: FluentTreasury(database: app.db)
            )
            let original = try await register(search: DecreeSearch("archived"))
            #expect(original?.total == 1)
            let entry = try #require(try await PublishedDecreeRecord.find(1, on: app.db))
            entry.title = "A revised title"
            try await entry.update(on: app.db)
            let stale = try await register(search: DecreeSearch("archived"))
            let revised = try await register(search: DecreeSearch("revised"))
            #expect(stale?.total == 0)
            #expect(revised?.total == 1)
            try await entry.delete(on: app.db)
            try await publish(2, "Another matter", on: app.db)
            let deleted = try await register(search: DecreeSearch("revised"))
            #expect(deleted?.total == 0)
        }
    }
}
