import Vapor

struct ParliamentViewController: RouteCollection, Sendable {
    let reader: any ParliamentaryReader
    var now: @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 }

    func boot(routes: any RoutesBuilder) throws {
        routes.get("parliament", ":day") { try await self.page($0, fragment: false) }
        routes.get("parliament", ":day", "minutes") { try await self.page($0, fragment: true) }
    }

    private func page(_ request: Request, fragment: Bool) async throws -> Response {
        let time = now()
        guard let day = request.parameters.get("day", as: Int.self), Sitting.isSession(day),
              let gallery = try await reader.gallery(for: day, at: time)
        else { throw Abort(.notFound) }
        let model = ParliamentViewModel(gallery, day: day, at: time)
        let template = fragment ? "ParliamentaryProceedings/minutes" : "ParliamentaryProceedings/index"
        let response = try await request.renderPage(template, model, allowing: .localRequests)
        response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
        if fragment { response.headers.replaceOrAdd(name: "X-Robots-Tag", value: "noindex") }
        return response
    }
}

struct ParliamentViewModel: Encodable, Sendable {
    struct Intervention: Encodable {
        let speaker: String
        let office: String
        let time: String
        let text: String
    }

    let navigation = SiteSection.sittings.navigation
    let metadata: PageMetadata
    let day: Int
    let question: String
    private(set) var interventions: [Intervention] = []
    private(set) var refresh: Int?
    private(set) var notice: String?

    init(_ gallery: ParliamentaryGallery, day: Int, at time: TimeInterval) {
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
        let released = broadcast.releases.prefix { $0 <= time }
        interventions = released.indices.map { index in
            let stamp = Date(timeIntervalSince1970: released[index])
            let turn = turns[index]
            return Intervention(
                speaker: broadcast.debate.cast.member(for: turn).rawValue, office: turn.office,
                time: stamp.formatted(Date.VerbatimFormatStyle.utcClock), text: broadcast.debate.lines[index]
            )
        }
        let next = broadcast.releases.dropFirst(released.count).first ?? broadcast.adjournedAt
        refresh = time < next ? Int(ceil(next - time)) : nil
    }
}
