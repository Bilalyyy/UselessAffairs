import Fluent
import Testing
import VaporTesting
@testable import UselessAffairs

struct BriefingTests {
    @Test func sharingUsesTheSiteOriginWhileTheFilmKeepsItsOriginalCase() throws {
        let local = BriefingViewModel(origin: nil)
        #expect(local.metadata.canonical == "/briefing")
        #expect(local.shareImage == nil)

        let origin = try #require(PublicOrigin("https://ministry.example.org/"))
        let hosted = BriefingViewModel(origin: origin)
        #expect(hosted.metadata.canonical == "https://ministry.example.org/briefing")
        #expect(hosted.shareImage == "https://ministry.example.org/assets/ministry/briefing.jpg")
        #expect(hosted.decreeURL == local.decreeURL)
    }

    @Test(arguments: [false, true])
    func homepageAndBriefingLinkToEachOther(sessions: Bool) async throws {
        try await withApp(configure: { app in
            let policy = try ConsultationPolicy(schedule: sessions ? .sessions : .duration)
            try await configure(app, policy: policy)
            try await app.autoMigrate()
        }) { app in
            let client = try app.testing()
            let home = try await client.sendRequest(.GET, "/")
            #expect(home.status == .ok)
            #expect(home.body.string.contains(#"href="/briefing""#))
            #expect(!home.body.string.contains("<video"))
            #expect(!home.body.string.contains("tigrisfiles.io"))
            #expect(home.headers.first(name: "Content-Security-Policy")?.contains("media-src") == false)

            let page = try await client.sendRequest(.GET, "/briefing")
            #expect(page.status == .ok)
            #expect(page.headers.first(name: "Set-Cookie") == nil)
            let html = page.body.string
            #expect(html.contains("<h1>Official ministerial briefing</h1>"))
            let caption = sessions ? "See the Ministry at work" : "Meet the Ministry"
            #expect(html.contains(#"class="briefing-tour" href="/""#))
            #expect(html.contains("Start the tour"))
            #expect(html.contains(#"class="tour-caption">\#(caption)</span>"#))
            #expect(html.contains("Read the transcript"))
            #expect(html.contains(#"href="https://ministry-of-useless-affairs-canya.sprites.app/decrees/142""#))
            #expect(html.contains(#"href="/consultations""#))
            #expect(html.contains("sittings/live.js") == sessions)
            #expect(try await client.sendRequest(.POST, "/briefing").status == .notFound)
        }
    }

    @Test func playbackIsOptInAndOnlyThePublishedFileIsAllowed() async throws {
        // The film must remain available even before the first migration or sitting.
        try await withApp(configure: { app in try await configure(app) }) { app in
            let client = try app.testing()
            let response = try await client.sendRequest(
                .GET, "/briefing?src=https://untrusted.example.org/movie.mp4", headers: ["Host": "untrusted.example.org"]
            )
            #expect(response.status == .ok)
            let html = response.body.string
            let model = BriefingViewModel()
            #expect(html.contains(#"rel="canonical" href="\#(model.metadata.canonical)""#))
            #expect(html.contains(#"poster="\#(model.poster)""#))
            #expect(html.contains(#"src="\#(model.videoURL)" type="video/mp4""#))
            #expect(html.contains(#"href="\#(model.videoURL)""#))
            #expect(html.contains(#"property="og:image""#) == (model.shareImage != nil))
            #expect(html.contains("<video controls playsinline"))
            #expect(html.contains(#"preload="none""#))
            #expect(!html.contains("autoplay") && !html.contains("untrusted.example.org"))
            let policy = try #require(response.headers.first(name: "Content-Security-Policy"))
            let directives = policy.components(separatedBy: "; ")
            #expect(directives.filter { $0.hasPrefix("media-src ") } == ["media-src " + model.videoURL])
            #expect(directives.contains("img-src 'self'"))
            #expect(directives.contains("form-action 'none'"))
            #expect(!policy.contains("untrusted.example.org"))

            let poster = try await client.sendRequest(.GET, model.poster)
            #expect(poster.status == .ok)
            #expect(poster.headers.contentType == .jpeg)
        }
    }
}
