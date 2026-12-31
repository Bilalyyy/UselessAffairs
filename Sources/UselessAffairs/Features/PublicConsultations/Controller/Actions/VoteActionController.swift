import Vapor

struct VoteActionController: RouteCollection, Sendable {
    let reader: any ConsultationReader
    let writer: any BallotWriter
    let secure: Bool
    let throttle = SubmissionThrottle()

    private struct Ballot: Content {
        let candidate: Int
        let token: String
        let returnTo: String?
    }

    func boot(routes: any RoutesBuilder) throws {
        routes.on(.POST, "consultations", ":day", "vote", body: .collect(maxSize: "2kb"), use: vote)
    }

    private func vote(_ request: Request) async throws -> Response {
        guard let day = request.parameters.get("day", as: Int.self) else { throw Abort(.notFound) }
        let name = BallotIdentity.cookieName(day: day, secure: secure)
        guard request.headers.first(name: "Sec-Fetch-Site") != "cross-site",
              let cookie = request.cookies[name]?.string, cookie.utf8.count <= 128 else { throw Abort(.forbidden) }
        guard let snapshot = try await reader.read(day: day) else { throw Abort(.notFound) }
        let identity = BallotIdentity(snapshot: snapshot, secure: secure, value: cookie)
        let ballot = try request.content.decode(Ballot.self)
        guard identity.cookie == cookie, identity.token == ballot.token else { throw Abort(.forbidden) }
        guard await throttle.allow(identity.marker) else { throw Abort(.tooManyRequests) }
        do {
            let outcome = try await writer.vote(day: day, candidate: ballot.candidate, marker: identity.marker)
            if outcome == .invalid { throw Abort(.badRequest) }
            // Only the live index follows future ballots. Never redirect to a supplied URL.
            return request.redirect(to: ballot.returnTo == "index" ? "/consultations" : "/consultations/\(day)")
        } catch ConsultationError.closed {
            throw Abort(.gone, reason: "This consultation has closed.")
        }
    }
}
