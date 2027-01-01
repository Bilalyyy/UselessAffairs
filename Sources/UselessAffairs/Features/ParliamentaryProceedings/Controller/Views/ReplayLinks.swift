import Vapor

/// Only installed galleries supply a reader. An unavailable archive must never
/// prevent access to a public record or a ballot.
struct ReplayLinks: Sendable {
    let reader: (any ParliamentaryReplayReader)?

    var hasPlayer: Bool { reader != nil }

    func link(for day: Int?, at time: TimeInterval, logger: Logger) async -> String? {
        guard let day else { return nil }
        return await links(for: [day], at: time, logger: logger)[day]
    }

    func links(for days: [Int], at time: TimeInterval, logger: Logger) async -> [Int: String] {
        guard let reader, !days.isEmpty else { return [:] }
        do {
            let available = try await reader.replayableDays(among: Set(days), at: time)
            return Dictionary(uniqueKeysWithValues: available.map { ($0, PublicRecordPath.parliamentaryGallery($0)) })
        } catch {
            logger.warning("Parliamentary archive unavailable for sittings \(days)")
            return [:]
        }
    }
}
