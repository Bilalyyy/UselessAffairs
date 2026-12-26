import Vapor

struct DecreeRegisterViewController: RouteCollection, Sendable {
    let readRegister: ReadDecreeRegister

    func boot(routes: any RoutesBuilder) throws {
        routes.get(use: index)
    }

    private func index(_ request: Request) async throws -> View {
        let entries = try await readRegister()
        return try await request.view.render("Decrees/index", DecreeRegisterViewModel(entries))
    }
}
