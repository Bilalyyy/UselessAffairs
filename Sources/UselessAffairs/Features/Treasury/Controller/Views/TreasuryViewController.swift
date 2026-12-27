import Vapor

struct TreasuryViewController: RouteCollection, Sendable {
    let readStatement: ReadMonthlyStatement

    func boot(routes: any RoutesBuilder) throws {
        routes.get("treasury", use: index)
    }

    private func index(_ request: Request) async throws -> View {
        let statement = try await readStatement(at: Date())
        return try await request.view.render("Treasury/index", TreasuryViewModel(statement))
    }
}
