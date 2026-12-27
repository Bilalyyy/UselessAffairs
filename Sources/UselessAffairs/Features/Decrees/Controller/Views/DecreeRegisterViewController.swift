import Vapor

struct DecreeRegisterViewController: RouteCollection, Sendable {
    let readRegister: ReadDecreeRegister

    func boot(routes: any RoutesBuilder) throws {
        routes.get("decrees", use: index)
    }

    private struct Query: Decodable {
        let page: Int?
        let through: Int?
    }

    private func index(_ request: Request) async throws -> Response {
        guard let query = try? request.query.decode(Query.self) else { throw Abort(.badRequest) }
        let number = query.page ?? 1
        guard number > 0 else { throw Abort(.badRequest) }
        if let through = query.through, through <= 0 { throw Abort(.badRequest) }
        guard let page = try await readRegister(page: number, through: query.through) else {
            throw Abort(.notFound)
        }
        return try await request.renderPage("Decrees/index", DecreeRegisterViewModel(page))
    }
}
