import Vapor

struct TreasuryViewController: RouteCollection, Sendable {
    let readStatement: ReadMonthlyStatement

    func boot(routes: any RoutesBuilder) throws {
        routes.get("treasury", use: index)
    }

    private func index(_ request: Request) async throws -> Response {
        let statement = try await readStatement(at: Date())
        return try await request.renderPage("Treasury/index", TreasuryViewModel(statement))
    }
}
