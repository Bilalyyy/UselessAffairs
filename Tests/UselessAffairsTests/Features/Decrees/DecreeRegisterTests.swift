import Fluent
import Testing
@testable import UselessAffairs
import VaporTesting

struct DecreeRegisterTests {
    private func prepare(_ app: Application) async throws {
        try await configure(app)
        try await app.autoMigrate()
    }

    @Test func emptyRegister() async throws {
        try await withApp(configure: prepare) { app in
            try await app.testing().test(.GET, "/", afterResponse: { response async in
                #expect(response.status == .ok)
                #expect(response.body.string.contains("No decrees have been published."))
                #expect(response.body.string.contains("fictional institution"))
            })
            try await app.autoRevert()
            try await app.autoMigrate()
            let count = try await PublishedDecreeRecord.query(on: app.db).count()
            #expect(count == 0)
        }
    }

    @Test func latestPublicationsAreBoundedOrderedAndEscaped() async throws {
        try await withApp(configure: prepare) { app in
            for number in 1...21 {
                let record = PublishedDecreeRecord()
                record.reference = "REF-\(number)"
                record.title = "<script>test</script>"
                try await record.create(on: app.db)
            }

            let register = ReadDecreeRegister(
                reader: FluentPublishedDecreeReader(database: app.db), treasury: FluentTreasury(database: app.db)
            )
            let entries = try await register()
            #expect(entries.map(\.reference) == (2...21).reversed().map { "REF-\($0)" })

            try await app.testing().test(.GET, "/", afterResponse: { response async in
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

    @Test func storedLinksMustStillMeetTheEvidencePolicy() {
        for address in [
            "javascript:alert(1)", "http://example.org", "https://user@example.org",
            "https://example.org:8443", "https://example.org/#fragment", "https://localhost"
        ] {
            #expect(DecreeRegisterViewModel.Link(address) == nil)
        }
        let address = "https://example.org/report?id=42&edition=1"
        let link = DecreeRegisterViewModel.Link(address)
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
                try await client.test(method, "/", afterResponse: { response async in
                    #expect(response.status == .notFound || response.status == .methodNotAllowed)
                })
            }
            try await client.test(.GET, "/assets/decrees/register.css", afterResponse: { response async in
                #expect(response.status == .ok)
            })
        }
    }
}
