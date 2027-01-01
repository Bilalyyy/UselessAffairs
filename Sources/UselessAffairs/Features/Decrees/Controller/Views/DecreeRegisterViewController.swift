import Vapor

struct DecreeRegisterViewController: RouteCollection, Sendable {
    let readRegister: ReadDecreeRegister
    let citizens: any CitizenProceedingReader
    let reviews: any ReviewReader
    let accepting: Bool
    let replays: ReplayLinks
    private let searchThrottle = SubmissionThrottle()

    func boot(routes: any RoutesBuilder) throws {
        routes.get("decrees", use: index)
        routes.get("decrees", ":publication", use: show)
    }

    private func show(_ request: Request) async throws -> Response {
        guard let id = request.parameters.get("publication", as: Int.self),
              let decree = try await readRegister.publication(id: id) else { throw Abort(.notFound) }
        let records = decree.content == nil ? [] : try await citizens.proceedings(for: id)
        let orders = decree.content == nil ? [] : try await reviews.reviews(for: id)
        let now = Date()
        let debateLinks = await replays.debate(
            for: decree.content?.day, at: now.timeIntervalSince1970, logger: request.logger
        )
        let model = DecreeViewModel(decree, records: records, reviews: orders, accepting: accepting,
                                    now: now, debateLinks: debateLinks)
        if model.proceedings.contains(where: { $0.action != nil || $0.refresh != nil }) {
            return try await request.renderPage("Decrees/show", model, allowing: .forms)
        }
        return try await request.renderPage("Decrees/show", model)
    }

    private func index(_ request: Request) async throws -> Response {
        do {
            return try await renderRegister(request)
        } catch {
            // Vapor's error middleware logs the full URL, including rejected search terms.
            request.url.query = nil
            throw error
        }
    }

    private func renderRegister(_ request: Request) async throws -> Response {
        let query = try RegisterQuery(request)
        let search: DecreeSearch?
        do {
            search = try DecreeSearch(query.search)
        } catch {
            throw Abort(.badRequest)
        }
        if search != nil, !(await searchThrottle.allow(nil)) { throw Abort(.tooManyRequests) }
        guard let page = try await readRegister(page: query.page, through: query.through, search: search) else {
            throw Abort(.notFound)
        }
        let days = page.entries.compactMap { $0.content?.day }
        let links = await replays.links(for: days, at: Date().timeIntervalSince1970, logger: request.logger)
        let model = DecreeRegisterViewModel(page, search: search, replayLinks: links)
        let response = try await request.renderPage("Decrees/index", model, allowing: .forms)
        if search != nil {
            response.headers.replaceOrAdd(name: "X-Robots-Tag", value: "noindex")
            response.headers.replaceOrAdd(name: "Referrer-Policy", value: "no-referrer")
        }
        return response
    }
}
