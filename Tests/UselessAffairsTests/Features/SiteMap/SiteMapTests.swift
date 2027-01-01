import Fluent
import Testing
@testable import UselessAffairs
import VaporTesting

struct SiteMapTests {
    @Test func metadataRequiresAnExplicitHTTPSOrigin() throws {
        for input in ["http://example.org", "https://user@example.org", "https://example.org/path",
                      "https://example.org:8443", "https://example.org?x=y", "https://example.org/#origin", "https://localhost"] {
            #expect(PublicOrigin(input) == nil)
        }
        let local = PageMetadata("Title", description: "Description", path: "/decrees/3", origin: nil)
        #expect(local.canonical == "/decrees/3")
        #expect(local.absoluteURL == nil)
        let origin = try #require(PublicOrigin("https://ministry.example.org/"))
        let metadata = PageMetadata("Title", description: "Description", path: "/decrees/3", origin: origin)
        #expect(metadata.absoluteURL == "https://ministry.example.org/decrees/3")
    }

    @Test func sitemapUsesOnlyTheConfiguredPublicOriginAndPublishedIDs() async throws {
        let origin = try #require(PublicOrigin("https://ministry.example.org"))
        try await withApp(configure: { app in
            try await configureDatabase(app)
            try await app.autoMigrate()
            let records = FluentPublicRecordIndex(database: app.db)
            try app.register(collection: SiteMapViewController(origin: origin, records: records))
        }) { app in
            let client = try app.testing()
            let empty = try await client.sendRequest(.GET, "/sitemap.xml")
            #expect(empty.body.string.contains("<loc>https://ministry.example.org/consultations</loc>"))
            #expect(empty.body.string.contains("<loc>https://ministry.example.org/briefing</loc>"))

            let publication = PublishedDecreeRecord()
            publication.id = 2
            publication.reference = "REF-2"
            publication.title = "A public decree"
            try await publication.create(on: app.db)
            let ballot = ConsultationRecord()
            ballot.id = 42
            ballot.poll = try Consultation(day: 42, options: [.init(id: 0, question: "Test matter")], now: 100, duration: 0)
            ballot.signingKey = Data(repeating: 0, count: 32)
            try await ballot.create(on: app.db)
            let map = try await client.sendRequest(.GET, "/sitemap.xml", headers: ["Host": "untrusted.example.org"])
            #expect(map.status == .ok)
            let xml = map.body.string
            #expect(xml.contains("<loc>https://ministry.example.org/decrees/2</loc>"))
            #expect(xml.contains("<loc>https://ministry.example.org/consultations/42</loc>"))
            #expect(!xml.contains("/consultations</loc>"))
            #expect(!xml.contains("/decrees/1</loc>"))
            #expect(!xml.contains("untrusted"))
            #expect(!xml.contains("/vote"))
            #expect(!xml.contains("Test matter"))
            #expect(!xml.contains("A public decree"))
            let robots = try await client.sendRequest(.GET, "/robots.txt")
            #expect(robots.body.string.contains("Sitemap: https://ministry.example.org/sitemap.xml"))
        }
    }
}
