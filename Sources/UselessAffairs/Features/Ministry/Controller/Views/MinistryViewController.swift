import Vapor

struct MinistryViewController: RouteCollection, Sendable {
    let ministry: ReadMinistry
    let replays: (any ParliamentaryReplayReader)?

    func boot(routes: any RoutesBuilder) throws {
        routes.get(use: index)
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
        let date = Date()
        let latest = try await ministry.latestCase(at: date)
        let hasReplay = await hasReplay(for: latest, at: date, logger: request.logger)
        let model = MinistryViewModel(latest, hasReplay: hasReplay)
        return try await request.renderPage("Ministry/index", model, allowing: .images)
    }

    private func hasReplay(for latest: MinistryCase?, at date: Date, logger: Logger) async -> Bool {
        guard let latest, let replays else { return false }
        do {
            return try await replays.hasReplay(for: latest.day, at: date.timeIntervalSince1970)
        } catch {
            // An optional archive must never prevent access to the published decree.
            logger.warning("Parliamentary archive unavailable for sitting \(latest.day)")
            return false
        }
    }
}
