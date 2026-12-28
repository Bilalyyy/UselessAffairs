import Vapor

struct LegalViewController: RouteCollection, Sendable {
    private struct Page: Encodable, Sendable {
        let metadata = PageMetadata(
            "Legal & Privacy", description: "Read the publication notice and learn how the Ministry handles ballot credentials, cookies and personal data.",
            path: "/legal"
        )
        let navigation = SiteSection.navigation()
        let isLegalPage = true
    }

    func boot(routes: any RoutesBuilder) throws {
        routes.get("legal") { request async throws -> Response in
            try await request.renderPage("Legal/index", Page())
        }
    }
}
