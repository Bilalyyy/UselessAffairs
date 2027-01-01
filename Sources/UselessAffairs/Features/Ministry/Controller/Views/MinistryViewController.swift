import Vapor

struct MinistryViewController: RouteCollection, Sendable {
    let ministry: ReadMinistry
    let replays: ReplayLinks
    var sittings: (any SittingReader)?
    var galleryAccess: CaseGalleryViewModel.Access?
    var now: @Sendable () -> Date = { Date() }

    func boot(routes: any RoutesBuilder) throws {
        routes.get(use: index)
        routes.get("briefing") { request async throws -> Response in
            let briefing = BriefingViewModel()
            return try await request.renderPage(
                "Ministry/briefing", briefing, allowing: .images, .mediaFile(url: briefing.videoURL)
            )
        }
        if sittings != nil {
            routes.get("ministry", "activity") { try await self.page($0, fragment: true) }
        }
        routes.get("ministry") { request in
            request.redirect(to: SiteSection.ministry.rawValue, redirectType: .permanent)
        }
    }

    private func index(_ request: Request) async throws -> Response {
        // Previously shared decree links used the root. Keep only the numeric archive parameters.
        if request.url.query != nil {
            let page = request.query[Int.self, at: "page"]
            let through = request.query[Int.self, at: "through"]
            if page != nil || through != nil {
                return request.redirect(to: SiteSection.register(page: page, through: through), redirectType: .permanent)
            }
        }
        return try await page(request, fragment: false)
    }

    private func page(_ request: Request, fragment: Bool) async throws -> Response {
        let date = now()
        let time = date.timeIntervalSince1970
        let latest = try await ministry.latestCase(at: date)
        let link = await replays.link(for: latest?.day, at: time, logger: request.logger)
        var model = MinistryViewModel(latest, replayLink: link, includeDirectory: !fragment)
        if let sittings {
            do {
                let board = try await sittings.board(at: time)
                let entry = board.featuredSitting
                let gallery = await CaseGalleryViewModel.read(
                    for: entry?.consultation, at: time, access: galleryAccess, hasPlayer: replays.hasPlayer, logger: request.logger
                )
                model.activity = MinistryActivityViewModel(board, current: entry, gallery: gallery)
            } catch {
                // Keep the directory available and let an open page retain its last verified edition.
                request.logger.warning("Ministry activity unavailable")
                if fragment { throw Abort(.serviceUnavailable) }
            }
        }
        let response = try await request.renderPage(fragment ? "Ministry/activity" : "Ministry/index", model, allowing: .images)
        if sittings != nil { response.headers.replaceOrAdd(name: .cacheControl, value: "no-store") }
        if fragment { response.headers.replaceOrAdd(name: "X-Robots-Tag", value: "noindex") }
        return response
    }
}
