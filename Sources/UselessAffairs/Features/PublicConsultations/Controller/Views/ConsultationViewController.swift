import Vapor

struct ConsultationViewController: RouteCollection, Sendable {
    let reader: any ConsultationReader & LatestBallotReader
    let cases: any ConsultationCaseReader
    let secure: Bool
    var hasBroadcast: (@Sendable (Int, TimeInterval) async throws -> Bool)?

    func boot(routes: any RoutesBuilder) throws {
        routes.get("consultations", use: page)
        routes.get("consultations", "availability", use: availability)
        routes.get("consultations", ":day", use: page)
        routes.get("consultations", ":day", "progress", use: progress)
    }

    // Waiting pages need only the existence of an open ballot. The regular
    // page request remains responsible for issuing the signed credential.
    private func availability(_ request: Request) async throws -> Response {
        let poll = try await reader.latestPoll()
        let response = Response(status: .noContent)
        if let poll, poll.isOpen(at: Date().timeIntervalSince1970) {
            response.status = .ok
            try response.content.encode(["day": poll.day])
        }
        response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
        response.headers.replaceOrAdd(name: "X-Robots-Tag", value: "noindex")
        return response
    }

    private struct Fragment: Encodable {
        let proceedings: CaseProgressViewModel
        let parliamentLink: String?
    }

    private func parliamentLink(for progress: CaseProgressViewModel, at time: TimeInterval, logger: Logger) async -> String? {
        guard let hasBroadcast, Sitting.isSession(progress.day) else { return nil }
        let current = Sitting(at: time)
        let path = "/parliament/\(progress.day)"
        if current.id == progress.day, current.procedure == .ordinary, progress.pending { return path }
        // A missing parliamentary archive must never interrupt an official ballot.
        do {
            return try await hasBroadcast(progress.day, time) ? path : nil
        } catch {
            logger.warning("Parliamentary archive unavailable for sitting \(progress.day)")
            return nil
        }
    }

    private func progress(_ request: Request) async throws -> Response {
        let now = Date().timeIntervalSince1970
        guard let day = request.parameters.get("day", as: Int.self),
              let status = try await cases.status(for: day, at: now)
        else { throw Abort(.notFound) }
        let progress = CaseProgressViewModel(status, day: day, now: now)
        let link = await parliamentLink(for: progress, at: now, logger: request.logger)
        let fragment = Fragment(proceedings: progress, parliamentLink: link)
        let response = try await request.renderPage("PublicConsultations/progress", fragment)
        response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
        // Only the complete consultation report belongs in search results.
        response.headers.replaceOrAdd(name: "X-Robots-Tag", value: "noindex")
        return response
    }

    private func page(_ request: Request) async throws -> Response {
        let day = request.parameters.get("day", as: Int.self)
        if request.parameters.get("day") != nil && day == nil { throw Abort(.notFound) }
        let snapshot = try await reader.read(day: day)
        if day != nil && snapshot == nil { throw Abort(.notFound) }
        let now = Date().timeIntervalSince1970
        var identity: BallotIdentity?
        var voted = false
        if let snapshot, snapshot.poll.isOpen(at: now) {
            let name = BallotIdentity.cookieName(day: snapshot.poll.day, secure: secure)
            let voter = BallotIdentity(snapshot: snapshot, secure: secure, value: request.cookies[name]?.string)
            voted = try await reader.participated(voter.marker)
            identity = voter
        }
        let archive: [ConsultationListing]
        if let day = snapshot?.poll.day {
            archive = try await reader.archive(excluding: day, at: now)
        } else {
            archive = []
        }
        var status: ConsultationCaseStatus?
        var featured: ConsultationListing?
        if let poll = snapshot?.poll, now >= poll.closes {
            status = try await cases.status(for: poll.day, at: now)
        } else if day == nil, let poll = snapshot?.poll, poll.isOpen(at: now),
                  let previous = archive.first, previous.closes <= now,
                  let previousStatus = try await cases.status(for: previous.day, at: now) {
            // The index follows the last selection while voting continues on the next matter.
            // Use the public listing, never the earlier ballot's signing key.
            featured = previous
            status = previousStatus
        }
        var model = ConsultationViewModel(
            poll: snapshot?.poll, now: now, token: identity?.token, voted: voted, archive: archive,
            status: status, featured: featured, isIndex: day == nil
        )
        if let progress = model.proceedings {
            model.parliamentLink = await parliamentLink(for: progress, at: now, logger: request.logger)
        }
        let response: Response
        if model.awaitingBallot || model.proceedings?.pending == true {
            response = try await request.renderPage("PublicConsultations/index", model, allowing: .forms, .localRequests)
        } else {
            response = try await request.renderPage("PublicConsultations/index", model, allowing: .forms)
        }
        response.headers.replaceOrAdd(name: .cacheControl, value: "private, no-store")
        // Lax preserves the credential on top-level links from other sites.
        // The POST also requires a signed form token and checks Fetch Metadata.
        if let identity, let snapshot, request.cookies[identity.name]?.string != identity.cookie {
            response.cookies[identity.name] = .init(
                string: identity.cookie, expires: Date(timeIntervalSince1970: snapshot.poll.closes),
                isSecure: secure, isHTTPOnly: true, sameSite: .lax
            )
        }
        return response
    }
}
