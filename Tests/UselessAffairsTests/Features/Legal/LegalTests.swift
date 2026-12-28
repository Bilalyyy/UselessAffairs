import Fluent
import Testing
import VaporTesting
@testable import UselessAffairs

struct LegalTests {
    @Test func disclosuresNeedNeitherDatabaseTablesNorVotingCredentials() async throws {
        try await withApp(configure: configure) { app in
            let client = try app.testing()
            let response = try await client.sendRequest(.GET, "/legal")
            let html = response.body.string
            #expect(response.status == .ok)
            #expect(response.headers.first(name: "Set-Cookie") == nil)
            #expect(response.headers.first(name: "Content-Security-Policy")?.contains("form-action 'none'") == true)
            #expect(html.contains("<h1>Legal &amp; Privacy</h1>"))
            #expect(html.contains("personal, non-commercial"))
            #expect(html.contains(#"href="mailto:contact@app-soon.com">contact@app-soon.com</a>"#))
            #expect(html.contains("Fly.io, Inc."))
            #expect(html.contains("2261 Market Street, #4990"))
            #expect(html.contains("id=\"cookies\""))
            #expect(html.contains("session storage"))
            #expect(html.contains("If storage is unavailable"))
            #expect(html.contains("has no effect on voting"))
            #expect(html.contains("participation marker"))
            #expect(html.contains("removes these markers from the live register"))
            #expect(!html.contains("no automatic deletion date"))
            #expect(html.contains("href=\"/assets/legal/notice.css\""))
            #expect(html.contains("href=\"/legal\" aria-current=\"page\""))
            #expect(html.components(separatedBy: "aria-current=").count == 2)
            #expect(!html.contains("<form"))
            #expect(!html.contains("cookie-notice.js"))
            #expect(!html.contains("cookie-notice.css"))
            #expect(!html.contains("id=\"cookie-notice\""))
            let post = try await client.sendRequest(.POST, "/legal")
            #expect(post.status == .notFound || post.status == .methodNotAllowed)
        }
    }

    @Test(arguments: ["/", "/consultations", "/decrees", "/treasury"])
    func noticeIsSeparateFromThePageAndSetsNoCookie(_ path: String) async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let client = try app.testing()
            let response = try await client.sendRequest(.GET, path)
            let html = response.body.string
            #expect(response.status == .ok)
            #expect(response.headers.first(name: "Set-Cookie") == nil)
            #expect(html.contains("The Ministry offers no optional cookies"))
            #expect(html.contains("href=\"/legal#cookies\""))
            #expect(html.contains("aria-labelledby=\"notice-title\" hidden"))
            #expect(html.contains("src=\"/assets/shared/cookie-notice.js\""))
            #expect(html.contains("href=\"/assets/shared/cookie-notice.css\""))
            let footerEnd = try #require(html.range(of: "</footer>"))
            #expect(html[footerEnd.upperBound...].contains("id=\"cookie-notice\""))
            #expect(html.components(separatedBy: "data-receipt=").count == 3)
            #expect(html.contains(">Refuse all</button>"))
            #expect(html.contains(">Refuse individually</button>"))
            #expect(html.contains("aria-label=\"Dismiss cookie notice\""))
        }
    }

    @Test(arguments: ["legal/notice.css", "shared/cookie-notice.css", "shared/cookie-notice.js"])
    func assetsAreAvailableWithoutCookies(_ path: String) async throws {
        try await withApp(configure: configure) { app in
            let response = try await app.testing().sendRequest(.GET, "/assets/\(path)")
            #expect(response.status == .ok)
            #expect(response.headers.first(name: "Set-Cookie") == nil)
        }
    }
}
