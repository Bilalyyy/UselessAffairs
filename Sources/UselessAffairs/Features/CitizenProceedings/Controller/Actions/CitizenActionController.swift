import Vapor

struct CitizenActionController: RouteCollection, Sendable {
    let writer: any CitizenFilingWriter
    let origin: PublicOrigin?
    private let throttle = SubmissionThrottle()

    func boot(routes: any RoutesBuilder) throws {
        routes.on(.POST, "decrees", ":publication", "proceedings", ":motion",
                  body: .collect(maxSize: "1kb"), use: file)
    }

    private func file(_ request: Request) async throws -> Response {
        guard let id = request.parameters.get("publication", as: Int.self), id > 0,
              let name = request.parameters.get("motion"), let motion = CitizenMotion(rawValue: name)
        else { throw Abort(.notFound) }
        // No identity or free-form fields. Only an empty, same-origin form
        // from the decree page can initiate either of these two public actions.
        let site = request.headers.first(name: "Sec-Fetch-Site")
        if let origin {
            guard request.headers[.origin] == [origin.value], site == nil || site == "same-origin"
            else { throw Abort(.forbidden) }
        } else {
            guard site == "same-origin" else { throw Abort(.forbidden) }
        }
        guard request.url.query == nil, request.body.data?.readableBytes ?? 0 == 0 else { throw Abort(.badRequest) }
        guard await throttle.allow("\(id)-\(motion.rawValue)") else { throw Abort(.tooManyRequests) }
        do {
            _ = try await writer.file(motion, publicationID: id)
        } catch ConsultationError.unavailable {
            throw Abort(.notFound)
        }
        return request.redirect(to: PublicRecordPath.decree(id) + "#" + motion.rawValue, redirectType: .normal)
    }
}
