import Vapor

struct LegalViewController: RouteCollection, Sendable {
    private struct Page: Encodable, Sendable {
        let navigation = SiteSection.navigation()
        let isLegalPage = true
    }

    func boot(routes: any RoutesBuilder) throws {
        routes.get("legal") { request async throws -> Response in
            try await request.renderPage("Legal/index", Page())
        }
    }
}
