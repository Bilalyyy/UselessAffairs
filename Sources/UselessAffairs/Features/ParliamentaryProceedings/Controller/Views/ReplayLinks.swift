import Vapor

/// One archive check supplies both links. A missing player only removes the 3D option.
struct ReplayLinks: Sendable {
    struct Debate: Encodable, Sendable {
        let transcript: String
        let replay: String?
    }

    private let reader: (any ParliamentaryReplayReader)?
    let hasPlayer: Bool

    init(reader: (any ParliamentaryReplayReader)?, playerInstalled: Bool = true) {
        self.reader = reader
        hasPlayer = reader != nil && playerInstalled
    }

    func debate(for day: Int?, at time: TimeInterval, logger: Logger) async -> Debate? {
        guard let day, await available([day], at: time, logger: logger).contains(day) else { return nil }
        return Debate(transcript: PublicRecordPath.parliament(day),
                      replay: hasPlayer ? PublicRecordPath.parliamentaryGallery(day) : nil)
    }

    func link(for day: Int?, at time: TimeInterval, logger: Logger) async -> String? {
        guard let day else { return nil }
        return await links(for: [day], at: time, logger: logger)[day]
    }

    func links(for days: [Int], at time: TimeInterval, logger: Logger) async -> [Int: String] {
        guard hasPlayer else { return [:] }
        let released = await available(days, at: time, logger: logger)
        return Dictionary(uniqueKeysWithValues: released.map { ($0, PublicRecordPath.parliamentaryGallery($0)) })
    }

    private func available(_ days: [Int], at time: TimeInterval, logger: Logger) async -> Set<Int> {
        guard let reader, !days.isEmpty else { return [] }
        do {
            return try await reader.replayableDays(among: Set(days), at: time)
        } catch {
            logger.warning("Parliamentary archive unavailable for sittings \(days)")
            return []
        }
    }
}
