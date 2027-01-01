import Vapor

struct CaseGalleryViewModel: Encodable {
    typealias Access = @Sendable (Int, TimeInterval) async throws -> GalleryAccess?

    // The home and consultation pages share the same public admission rules.
    // An unavailable gallery must never block a vote or hide the case.
    static func read(
        for day: Int?, at time: TimeInterval, access: Access?, hasPlayer: Bool, logger: Logger
    ) async -> Self? {
        guard let day, Sitting.isSession(day), let access else { return nil }
        do {
            guard let status = try await access(day, time) else { return nil }
            return Self(status, day: day, hasPlayer: hasPlayer)
        } catch {
            logger.warning("Parliamentary archive unavailable for sitting \(day)")
            return nil
        }
    }

    let state: String
    let label: String
    let path: String?
    private(set) var opensAt: Int?
    private(set) var openingUTC: String?

    init(_ access: GalleryAccess, day: Int, hasPlayer: Bool) {
        let destination = hasPlayer ? PublicRecordPath.parliamentaryGallery(day) : PublicRecordPath.parliament(day)
        switch access {
        case .closed(let reason):
            state = "closed"
            label = reason.notice
            path = nil
        case .scheduled(let time):
            state = "scheduled"
            label = "Public gallery opens in"
            path = nil
            opensAt = Int(time)
            openingUTC = Date(timeIntervalSince1970: time).formatted(Date.VerbatimFormatStyle.utcClockWithSeconds)
        case .open:
            state = "open"
            label = hasPlayer ? "Enter the public gallery" : "Open the written record"
            path = destination
        case .live:
            state = "live"
            label = hasPlayer ? "Attend the sitting" : "Follow the written record"
            path = destination
        case .adjourned:
            state = hasPlayer ? "replay" : "record"
            label = hasPlayer ? "Watch the replay" : "Read the minutes"
            path = destination
        }
    }
}
