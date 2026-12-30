import Vapor

struct DecreeRegisterViewController: RouteCollection, Sendable {
    let readRegister: ReadDecreeRegister
    let citizens: any CitizenProceedingReader
    let reviews: any ReviewReader
    let accepting: Bool

    func boot(routes: any RoutesBuilder) throws {
        routes.get("decrees", use: index)
        routes.get("decrees", ":publication", use: show)
    }

    private func show(_ request: Request) async throws -> Response {
        guard let id = request.parameters.get("publication", as: Int.self),
              let decree = try await readRegister.publication(id: id) else { throw Abort(.notFound) }
        let records = decree.content == nil ? [] : try await citizens.proceedings(for: id)
        let orders = decree.content == nil ? [] : try await reviews.reviews(for: id)
        let model = DecreeViewModel(decree, records: records, reviews: orders, accepting: accepting)
        if model.proceedings.contains(where: { $0.action != nil || $0.refresh != nil }) {
            return try await request.renderPage("Decrees/show", model, allowing: .forms)
        }
        return try await request.renderPage("Decrees/show", model)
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
