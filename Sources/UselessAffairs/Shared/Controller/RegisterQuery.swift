import Vapor

/// Both registers use the same page numbering and optional upper bound.
/// Search terms are interpreted and validated by the decree register alone.
struct RegisterQuery: Sendable {
    let page: Int
    let through: Int?
    let search: String?

    private struct Parameters: Decodable {
        let page: Int?
        let through: Int?
        let q: String?
    }

    init(_ request: Request) throws {
        guard (request.url.query?.utf8.count ?? 0) <= 1024,
              let parameters = try? request.query.decode(Parameters.self) else { throw Abort(.badRequest) }
        page = parameters.page ?? 1
        through = parameters.through
        search = parameters.q
        guard page > 0 else { throw Abort(.badRequest) }
        if let through, through <= 0 { throw Abort(.badRequest) }
    }
}
