import Vapor

struct MinistryViewController: RouteCollection, Sendable {
    let ministry: ReadMinistry
    let replays: ReplayLinks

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
        let link = await replays.link(for: latest?.day, at: date.timeIntervalSince1970, logger: request.logger)
        let model = MinistryViewModel(latest, replayLink: link)
        return try await request.renderPage("Ministry/index", model, allowing: .images)
    }
}
