import Vapor

struct ParliamentViewController: RouteCollection, Sendable {
    let reader: any ParliamentaryReader
    let treasury: any CaseExpenditureReader
    var hasPlayer = false
    var recordings: (any RecordingReader)?
    var now: @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 }

    func boot(routes: any RoutesBuilder) throws {
        routes.get("parliament", ":day") { try await self.page($0, .record) }
        routes.get("parliament", ":day", "minutes") { try await self.page($0, .minutes) }
        if hasPlayer {
            routes.get("parliament", ":day", "gallery") { try await self.page($0, .gallery) }
        }
    }

    private enum Page { case record, minutes, gallery }

    private func page(_ request: Request, _ page: Page) async throws -> Response {
        let time = now()
        guard let day = request.parameters.get("day", as: Int.self), Sitting.isSession(day),
              let gallery = try await reader.gallery(for: day, at: time)
        else { throw Abort(.notFound) }
        var model = ParliamentViewModel(gallery, day: day, at: time, hasPlayer: hasPlayer)
        let response: Response
        switch page {
        case .gallery:
            guard var replay = model.replay else { throw Abort(.notFound) }
            var source = Request.PageCapability.localRequests
            do {
                if let track = try await recordings?.recording(day: day) {
                    replay.recording = track.url
                    replay.frames = track.frames.map(String.init).joined(separator: ",")
                    source = .recording(origin: track.origin)
                }
            } catch {
                request.logger.warning("Parliamentary audio unavailable for sitting \(day)")
            }
            // Read the ledger after the recording so a delivered track always
            // includes its charge, even if it arrived during this request.
            replay.cost = await cost(of: day, logger: request.logger)
            response = try await request.renderPage("ParliamentaryProceedings/gallery", replay,
                                                    allowing: .media, source)
        case .record, .minutes:
            if case .broadcasting(let debate) = gallery, time >= debate.clock.adjournedAt {
                model.cost = await cost(of: day, logger: request.logger)
            }
            let template = page == .minutes ? "ParliamentaryProceedings/minutes" : "ParliamentaryProceedings/index"
            response = try await request.renderPage(template, model, allowing: .localRequests)
        }
        response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
        if page != .record { response.headers.replaceOrAdd(name: "X-Robots-Tag", value: "noindex") }
        return response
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

struct ParliamentViewModel: Encodable, Sendable {
    struct Intervention: Encodable {
        let speaker: String
        let office: String
        let time: String
        let text: String
    }

    // This is the entire public player contract. Never encode a dossier or the private clerk record.
    struct Replay: Encodable, Sendable {
        let number: Int
        let question: String
        let cast: ParliamentaryCast
        let lines: [String]
        var recording: String?
        var frames: String?
        var cost: String?
    }

    var cost: String?
    private(set) var replay: Replay?
    let navigation = SiteSection.sittings.navigation
    let metadata: PageMetadata
    let day: Int
    let question: String
    private(set) var interventions: [Intervention] = []
    private(set) var refresh: Int?
    private(set) var notice: String?

    init(_ gallery: ParliamentaryGallery, day: Int, at time: TimeInterval, hasPlayer: Bool = false) {
        self.day = day
        switch gallery {
        case .waiting(let subject):
            question = subject
            notice = "The House will sit as soon as both sides are in a position to disagree."
            refresh = 15
        case .unavailable(let subject):
            question = subject
            notice = "No parliamentary exchange was entered in the record for this sitting."
        case .broadcasting(let broadcast):
            question = broadcast.matter.question
        }
        metadata = PageMetadata("Parliamentary proceedings · \(day)", description: question, path: "/parliament/\(day)")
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
            replay = Replay(number: day, question: question, cast: broadcast.debate.cast,
                            lines: interventions.map(\.text))
        }
        let next = clock.releases.dropFirst(released.count).first ?? clock.adjournedAt
        refresh = time < next ? Int(ceil(next - time)) : nil
    }
}
