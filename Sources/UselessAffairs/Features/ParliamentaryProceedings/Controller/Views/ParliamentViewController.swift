import Vapor

struct ParliamentViewController: RouteCollection, Sendable {
    let reader: any ParliamentaryReader & ParliamentaryReplayReader
    let treasury: any CaseExpenditureReader
    var hasPlayer = false
    var recordings: (any RecordingReader)?
    var now: @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 }

    func boot(routes: any RoutesBuilder) throws {
        routes.get("parliament", ":day") { try await self.page($0, .record) }
        routes.get("parliament", ":day", "minutes") { try await self.page($0, .minutes) }
        routes.get("parliament", ":day", "decision") { try await self.page($0, .decision) }
        if hasPlayer {
            routes.get("parliament", ":day", "gallery") { try await self.page($0, .gallery) }
            routes.get("parliament", ":day", "recording") { try await self.page($0, .recording) }
        }
    }

    private enum Page { case record, minutes, gallery, recording, decision }

    private func page(_ request: Request, _ page: Page) async throws -> Response {
        let time = now()
        guard let day = request.parameters.get("day", as: Int.self), Sitting.isSession(day) else {
            throw Abort(.notFound)
        }
        let response: Response
        if page == .decision {
            // A decree can appear during playback. A published ruling must remain
            // reachable even if the parliamentary archive has since gone offline.
            guard time >= SittingClock(day).galleryOpening else { throw Abort(.notFound) }
            let path: String
            if let ruling = await ruling(for: day, logger: request.logger) {
                path = ruling
            } else {
                guard try await reader.gallery(for: day, at: time) != nil else { throw Abort(.notFound) }
                path = PublicRecordPath.consultation(day)
            }
            response = request.redirect(to: path, redirectType: .normal)
        } else if page == .recording {
            // Poll the same release clock as the register, without loading the private dossier
            // or formatting the five interventions on every request.
            guard try await reader.hasReplay(for: day, at: time) else { throw Abort(.notFound) }
            let status = try await recording(day: day, at: time, logger: request.logger)
            var update = RecordingUpdate(number: day, status: status)
            if !update.pending { update.cost = await cost(of: day, logger: request.logger) }
            response = Response()
            try response.content.encode(update)
        } else {
            response = try await render(request, page, day: day, at: time)
        }
        response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
        if page != .record { response.headers.replaceOrAdd(name: "X-Robots-Tag", value: "noindex") }
        return response
    }

    private func recording(day: Int, at time: TimeInterval, logger: Logger) async throws -> RecordingStatus? {
        do {
            return try await recordings?.recording(day: day, at: time)
        } catch {
            logger.warning("Parliamentary audio unavailable for sitting \(day)")
            throw Abort(.serviceUnavailable)
        }
    }

    private func render(_ request: Request, _ page: Page, day: Int, at time: TimeInterval) async throws -> Response {
        guard let gallery = try await reader.gallery(for: day, at: time) else { throw Abort(.notFound) }
        var model = ParliamentViewModel(gallery, day: day, at: time, hasPlayer: hasPlayer)
        if page == .record || (page == .gallery && model.replay != nil),
           let path = await ruling(for: day, logger: request.logger) {
            model.decision = .init(path: path, label: "Read the decree")
        }
        var status: RecordingStatus?
        if model.replay != nil {
            // An unavailable recording must not prevent reading or playing the captions.
            status = try? await recording(day: day, at: time, logger: request.logger)
            model.replay?.audio = RecordingUpdate(number: day, status: status)
        }
        if page == .gallery {
            if model.replay == nil {
                // A stale invitation still identifies a public case. The reader
                // returns nil for unknown sittings and those whose doors have yet to open.
                return try await request.renderPage("ParliamentaryProceedings/gallery", model, allowing: .localRequests)
            }
            // The recording and its charge commit together. Read the ledger second.
            model.cost = await cost(of: day, logger: request.logger)
            let source: Request.PageCapability = switch status {
            case .pending(let origin): .recording(origin: origin)
            case .ready(let track): .recording(origin: track.origin)
            case .awaitingRepair, nil: .localRequests
            }
            return try await request.renderPage("ParliamentaryProceedings/gallery", model, allowing: .media, source)
        }
        if case .broadcasting(let debate) = gallery, time >= debate.clock.adjournedAt {
            model.cost = await cost(of: day, logger: request.logger)
        }
        let template = page == .minutes ? "ParliamentaryProceedings/minutes" : "ParliamentaryProceedings/index"
        return try await request.renderPage(template, model, allowing: .localRequests)
    }

    private func ruling(for day: Int, logger: Logger) async -> String? {
        // A transient register outage should not take the public debate offline.
        do {
            return try await reader.publicationID(for: day).map(PublicRecordPath.ruling)
        } catch {
            logger.warning("Decree lookup unavailable for sitting \(day)")
            return nil
        }
    }

    private func cost(of day: Int, logger: Logger) async -> String? {
        // The public record remains readable even when the separate ledger is unavailable.
        do {
            let id = Investigation.id(forConsultation: day)
            return try await treasury.expenditures(for: [id])[id]?.parliament.map(ministerialAmount)
        } catch {
            logger.warning("Treasury statement unavailable for sitting \(day)")
            return nil
        }
    }
}

// Initial admission and subsequent polls expose the same public recording fields.
struct RecordingUpdate: Content {
    let number: Int
    let pending: Bool
    var repairNotice: String?
    var recording: String?
    var frames: String?
    var cost: String?

    init(number: Int, status: RecordingStatus?) {
        self.number = number
        switch status {
        case .pending: pending = true
        case .awaitingRepair:
            pending = false
            repairNotice = "Subtitles only. The Department of Parliamentary Acoustics has temporarily misplaced the voices of its members."
        case .ready(let track):
            pending = false
            recording = track.url
            frames = track.frames.map(String.init).joined(separator: ",")
        case nil: pending = false
        }
    }
}

struct ParliamentViewModel: Encodable, Sendable {
    struct Intervention: Encodable {
        let speaker: String
        let office: String
        let time: String
        let text: String
    }

    // Only a released replay carries the cast and the five speeches.
    struct Replay: Encodable, Sendable {
        let cast: ParliamentaryCast
        let lines: [String]
        var audio: RecordingUpdate?
    }

    struct DecisionLink: Encodable, Sendable {
        let path: String
        let label: String
    }

    var cost: String?
    var decision: DecisionLink
    var replay: Replay?
    let navigation = SiteSection.sittings.navigation
    let metadata: PageMetadata
    let day: Int
    let question: String
    private(set) var interventions: [Intervention] = []
    private(set) var refresh: Int?
    private(set) var notice: String?

    init(_ gallery: ParliamentaryGallery, day: Int, at time: TimeInterval, hasPlayer: Bool = false) {
        self.day = day
        let recordPath = PublicRecordPath.parliament(day)
        // All exits check again at click time unless the ruling is already known.
        decision = .init(path: recordPath + "/decision", label: "Check for the decree")
        switch gallery {
        case .waiting(let subject):
            question = subject
            notice = "The House will sit as soon as both sides are in a position to disagree."
            refresh = 15
        case .closed(let subject, let reason):
            question = subject
            notice = reason.notice
        case .unavailable(let subject):
            question = subject
            notice = "No parliamentary exchange was entered in the record for this sitting."
        case .broadcasting(let broadcast):
            question = broadcast.matter.question
        }
        metadata = PageMetadata("Parliamentary proceedings · \(day)", description: question, path: recordPath)
        guard case .broadcasting(let broadcast) = gallery else { return }
        let turns = ParliamentaryTurn.allCases
        let clock = broadcast.clock
        let released = clock.releases.prefix { $0 <= time }
        interventions = released.indices.map { index in
            let stamp = Date(timeIntervalSince1970: released[index])
            let turn = turns[index]
            return Intervention(
                speaker: broadcast.debate.cast.member(for: turn).rawValue, office: turn.office,
                time: stamp.formatted(Date.VerbatimFormatStyle.utcClock), text: broadcast.debate.lines[index]
            )
        }
        if hasPlayer, clock.canReplay(at: time) {
            replay = Replay(cast: broadcast.debate.cast, lines: interventions.map(\.text))
        }
        let next = clock.releases.dropFirst(released.count).first ?? clock.adjournedAt
        refresh = time < next ? Int(ceil(next - time)) : nil
    }
}
