import Vapor

struct MinistryViewController: RouteCollection, Sendable {
    let ministry: ReadMinistry

    func boot(routes: any RoutesBuilder) throws {
        routes.get("ministry", use: index)
    }

    private func index(_ request: Request) async throws -> Response {
        let latest = try await ministry.latestCase(at: Date())
        return try await request.renderPage("Ministry/index", MinistryViewModel(latest), allowing: .images)
    }
}
