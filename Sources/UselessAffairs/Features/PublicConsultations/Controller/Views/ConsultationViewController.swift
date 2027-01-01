import Vapor

struct ConsultationViewController: RouteCollection, Sendable {
    let reader: any ConsultationRegisterReader
    let cases: any ConsultationCaseReader
    let secure: Bool
    let replays: ReplayLinks
    var galleryAccess: (@Sendable (Int, TimeInterval) async throws -> GalleryAccess?)?
    var now: @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 }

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
        if let poll, poll.isOpen(at: now()) {
            response.status = .ok
            try response.content.encode(["day": poll.day])
        }
        response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
        response.headers.replaceOrAdd(name: "X-Robots-Tag", value: "noindex")
        return response
    }

    private struct Fragment: Encodable {
        let proceedings: CaseProgressViewModel
    }

    private func proceedings(for day: Int, at time: TimeInterval, logger: Logger) async throws -> CaseProgressViewModel? {
        guard let status = try await cases.status(for: day, at: time) else { return nil }
        var gallery: CaseGalleryViewModel?
        // A missing parliamentary archive must never interrupt an official ballot.
        if let galleryAccess, Sitting.isSession(day) {
            do {
                if let access = try await galleryAccess(day, time) {
                    gallery = CaseGalleryViewModel(access, day: day, hasPlayer: replays.hasPlayer)
                }
            } catch {
                logger.warning("Parliamentary archive unavailable for sitting \(day)")
            }
        }
        return CaseProgressViewModel(status, day: day, now: time, gallery: gallery)
    }

    private func progress(_ request: Request) async throws -> Response {
        guard let day = request.parameters.get("day", as: Int.self),
              let progress = try await proceedings(for: day, at: now(), logger: request.logger)
        else { throw Abort(.notFound) }
        let fragment = Fragment(proceedings: progress)
        let response = try await request.renderPage("PublicConsultations/progress", fragment)
        response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
        // Only the complete consultation report belongs in search results.
        response.headers.replaceOrAdd(name: "X-Robots-Tag", value: "noindex")
        return response
    }

    private func readArchive(
        _ query: RegisterQuery, scope: ConsultationArchive?, at time: TimeInterval
    ) async throws -> ConsultationPage {
        guard let scope else {
            guard query.page == 1, query.through == nil else { throw Abort(.notFound) }
            return .empty
        }
        guard let page = try await reader.archive(scope, page: query.page, through: query.through, at: time)
        else { throw Abort(.notFound) }
        return page
    }

    private func page(_ request: Request) async throws -> Response {
        let query = try RegisterQuery(request)
        let day = request.parameters.get("day", as: Int.self)
        if request.parameters.get("day") != nil && day == nil { throw Abort(.notFound) }
        let snapshot = try await reader.read(day: day)
        if day != nil && snapshot == nil { throw Abort(.notFound) }
        let now = self.now()
        var progress: CaseProgressViewModel?
        var featured: ConsultationListing?
        if let poll = snapshot?.poll, now >= poll.closes {
            progress = try await proceedings(for: poll.day, at: now, logger: request.logger)
        } else if day == nil, let poll = snapshot?.poll, poll.isOpen(at: now),
                  let previous = try await reader.previous(before: poll.day, at: now), previous.closes <= now,
                  let previousProgress = try await proceedings(for: previous.day, at: now, logger: request.logger) {
            // Browsing an older page must never change the case tracked above the ballot.
            featured = previous
            progress = previousProgress
        }
        let scope = snapshot.map { item -> ConsultationArchive in
            day == nil ? .before(featured?.day ?? item.poll.day) : .excluding(item.poll.day)
        }
        let archive = try await readArchive(query, scope: scope, at: now)
        let closed = archive.entries.filter { $0.closes <= now }.map(\.day)
        let links = await replays.links(for: closed, at: now, logger: request.logger)

        var identity: BallotIdentity?
        var voted = false
        if let snapshot, snapshot.poll.isOpen(at: now) {
            let name = BallotIdentity.cookieName(day: snapshot.poll.day, secure: secure)
            let voter = BallotIdentity(snapshot: snapshot, secure: secure, value: request.cookies[name]?.string)
            voted = try await reader.participated(voter.marker)
            identity = voter
        }
        let model = ConsultationViewModel(
            poll: snapshot?.poll, now: now, token: identity?.token, voted: voted, archive: archive,
            replayLinks: links, proceedings: progress, featured: featured, isIndex: day == nil
        )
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
