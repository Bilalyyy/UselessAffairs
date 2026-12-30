import Fluent
import Testing
@testable import UselessAffairs
import VaporTesting

struct DecreeRegisterTests {
    private func prepare(_ app: Application) async throws {
        try await configure(app)
        try await app.autoMigrate()
    }

    private func publish(_ numbers: ClosedRange<Int>, on db: any Database) async throws {
        for number in numbers {
            let record = PublishedDecreeRecord()
            record.reference = "REF-\(number)"
            record.title = "<script>test</script>"
            try await record.create(on: db)
        }
    }

    @Test func emptyRegister() async throws {
        try await withApp(configure: prepare) { app in
            try await app.testing().test(.GET, "/decrees", afterResponse: { response async in
                #expect(response.status == .ok)
                #expect(response.body.string.contains("No decrees have been published."))
                #expect(response.body.string.contains("fictional institution"))
                #expect(!response.body.string.contains("Decree pages"))
            })
            try await app.autoRevert()
            try await app.autoMigrate()
            let count = try await PublishedDecreeRecord.query(on: app.db).count()
            #expect(count == 0)
        }
    }

    @Test func latestPublicationsAreBoundedOrderedAndEscaped() async throws {
        try await withApp(configure: prepare) { app in
            try await publish(1...21, on: app.db)

            let register = ReadDecreeRegister(
                reader: FluentPublishedDecreeReader(database: app.db), treasury: FluentTreasury(database: app.db)
            )
            let first = try #require(try await register())
            #expect(first.entries.map(\.reference) == (17...21).reversed().map { "REF-\($0)" })
            #expect(first.pageCount == 5)
            var references = first.entries.map(\.reference)
            for number in 2...first.pageCount {
                let page = try #require(try await register(page: number, through: first.through))
                references += page.entries.map(\.reference)
            }
            #expect(references == (1...21).reversed().map { "REF-\($0)" })

            try await app.testing().test(.GET, "/decrees", afterResponse: { response async in
                let html = response.body.string
                #expect(response.status == .ok)
                #expect(html.contains("REF-21"))
                #expect(!html.contains(">REF-1<"))
                #expect(!html.contains("<script>"))
                #expect(html.contains("&lt;script&gt;"))
            })
            let count = try await PublishedDecreeRecord.query(on: app.db).count()
            #expect(count == 21)
        }
    }

    @Test func pageLinksKeepTheirPlaceWhenANewDecreeAppears() async throws {
        try await withApp(configure: prepare) { app in
            let client = try app.testing()
            try await publish(1...5, on: app.db)
            let single = try await client.sendRequest(.GET, "/decrees")
            #expect(!single.body.string.contains("Decree pages"))

            try await publish(6...11, on: app.db)
            let first = try await client.sendRequest(.GET, "/decrees")
            #expect(first.body.string.contains("Page 1 of 3"))
            #expect(!first.body.string.contains("rel=\"prev\""))
            #expect(first.body.string.contains("href=\"/decrees?page=2&amp;through=11\""))

            try await publish(12...12, on: app.db)
            let second = try await client.sendRequest(.GET, "/decrees?page=2&through=11")
            let html = second.body.string
            #expect(second.status == .ok)
            #expect(html.contains("Page 2 of 3"))
            #expect(html.contains("href=\"/decrees?page=1&amp;through=11\""))
            #expect(html.contains("href=\"/decrees?page=3&amp;through=11\""))
            #expect(html.contains("href=\"/decrees\">Latest publications"))
            #expect(!html.contains(">REF-7<"))
            #expect(html.contains(">REF-6<"))
            #expect(html.contains(">REF-2<"))

            let last = try await client.sendRequest(.GET, "/decrees?page=3&through=11")
            #expect(last.body.string.contains("Page 3 of 3"))
            #expect(last.body.string.contains(">REF-1<"))
            #expect(!last.body.string.contains("rel=\"next\""))
            let back = try await client.sendRequest(.GET, "/decrees?page=1&through=11")
            #expect(!back.body.string.contains(">REF-12<"))
            #expect(back.body.string.contains(">REF-7<"))
            let current = try await client.sendRequest(.GET, "/decrees")
            #expect(current.body.string.contains(">REF-12<"))
            let saved = try await client.sendRequest(.GET, "/decrees?through=5")
            #expect(saved.body.string.contains("id=\"REF-5\""))
            #expect(!saved.body.string.contains("id=\"REF-6\""))
            #expect(!saved.body.string.contains("Decree pages"))
            #expect(saved.body.string.contains("href=\"/decrees\">Latest publications"))
        }
    }

    @Test func missingPublicationCannotSilentlySelectAnEarlierDecree() async throws {
        try await withApp(configure: prepare) { app in
            try await publish(1...5, on: app.db)
            // Database-generated IDs are ordered, but need not be consecutive.
            let record = PublishedDecreeRecord()
            record.id = 9
            record.reference = "REF-9"
            record.title = "A later decree"
            try await record.create(on: app.db)
            let client = try app.testing()
            let missing = try await client.sendRequest(.GET, "/decrees?through=8")
            #expect(missing.status == .notFound)
            let detail = try await client.sendRequest(.GET, "/decrees/8")
            #expect(detail.status == .notFound)
            let older = try await client.sendRequest(.GET, "/decrees?page=2&through=9")
            #expect(older.status == .ok)
            #expect(older.body.string.contains("Page 2 of 2"))
            #expect(older.body.string.contains("id=\"REF-1\""))
        }
    }

    @Test func invalidPagesAreRejectedWithoutWrappingOrReturningTheFirstPage() async throws {
        try await withApp(configure: prepare) { app in
            let client = try app.testing()
            try await publish(1...10, on: app.db)
            for query in [
                "page=0", "page=-1", "page=abc", "page=2.5", "page=", "page=\(Int.max)0",
                "through=no", "through=-1", "through=0", "through="
            ] {
                let response = try await client.sendRequest(.GET, "/decrees?\(query)")
                #expect(response.status == .badRequest, "\(query)")
            }
            for query in ["page=3", "through=11", "page=2&through=5", "page=\(Int.max)"] {
                let response = try await client.sendRequest(.GET, "/decrees?\(query)")
                #expect(response.status == .notFound, "\(query)")
            }
        }
    }

    @Test func storedLinksMustStillMeetTheEvidencePolicy() {
        for address in [
            "javascript:alert(1)", "http://example.org", "https://user@example.org",
            "https://example.org:8443", "https://example.org/#fragment", "https://localhost"
        ] {
            #expect(DecreeViewModel.Link(address) == nil)
        }
        let address = "https://example.org/report?id=42&edition=1"
        let link = DecreeViewModel.Link(address)
        #expect(link?.host == "example.org")
        #expect(link?.url == address)
    }

    @Test func publicSurfaceIsReadOnly() async throws {
        try await withApp(configure: prepare) { app in
            let client = try app.testing()
            for path in ["/hello", "/todos", "/runtime/data/ministry.sqlite", "/Resources/Views/Decrees/index.leaf"] {
                try await client.test(.GET, path, afterResponse: { response async in
                    #expect(response.status == .notFound)
                })
            }
            for method in [HTTPMethod.POST, .PUT, .PATCH, .DELETE] {
                for path in ["/decrees", "/decrees/1"] {
                    try await client.test(method, path, afterResponse: { response async in
                        #expect(response.status == .notFound || response.status == .methodNotAllowed)
                    })
                }
            }
            try await client.test(.GET, "/assets/decrees/register.css", afterResponse: { response async in
                #expect(response.status == .ok)
            })
        }
    }
    @Test func cardsKeepStableDestinationsAndEscapeTheDetailTitle() async throws {
        try await withApp(configure: prepare) { app in
            let client = try app.testing()
            try await publish(1...1, on: app.db)
            let first = try await client.sendRequest(.GET, "/decrees")
            #expect(first.body.string.contains(#"class="register-card" href="/decrees/1""#))
            #expect(first.body.string.contains("View entry"))
            #expect(!first.body.string.contains("/assets/decrees/share.js"))
            try await publish(2...7, on: app.db)
            let detail = try await client.sendRequest(.GET, "/decrees/1?from=private-query")
            #expect(detail.status == .ok)
            let html = detail.body.string
            #expect(html.contains("<title>&lt;script&gt;test&lt;/script&gt; · REF-1"))
            let permalink = "\(PublicOrigin.configured?.value ?? "")/decrees/1"
            #expect(html.contains(#"rel="canonical" href="\#(permalink)""#))
            #expect(html.contains(#"rel="bookmark" href="\#(permalink)""#))
            #expect(html.contains(#"defer src="/assets/decrees/share.js""#))
            #expect(!html.contains("private-query"))
            #expect(html.contains(#"href="/decrees" aria-current="page""#))
            #expect(html.contains("Only the title and reference"))
            #expect(!html.contains("REF-2"))
            #expect(!html.contains("<script>"))
            for suffix in ["0", "-1", "8", "not-an-id"] {
                let missing = try await client.sendRequest(.GET, "/decrees/" + suffix)
                #expect(missing.status == .notFound)
            }
            let archive = try await client.sendRequest(.GET, "/decrees?page=2&through=7")
            #expect(archive.body.string.contains(#"rel="canonical" href="\#(PublicOrigin.configured?.value ?? "")/decrees?page=2""#))
            #expect(archive.body.string.contains("Register of Decrees · Page 2"))
        }
    }
}
