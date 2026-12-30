import Vapor

struct SittingViewController: RouteCollection, Sendable {
    let reader: any SittingReader
    var now: @Sendable () -> Double = { Date().timeIntervalSince1970 }

    func boot(routes: any RoutesBuilder) throws {
        routes.get("sittings") { try await self.page($0, fragment: false) }
        routes.get("sittings", "live") { try await self.page($0, fragment: true) }
    }

    private func page(_ request: Request, fragment: Bool) async throws -> Response {
        let model = try await SittingViewModel(reader.board(at: now()))
        let response = try await request.renderPage(fragment ? "Sittings/board" : "Sittings/index", model)
        response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
        if fragment { response.headers.replaceOrAdd(name: "X-Robots-Tag", value: "noindex") }
        return response
    }
}
