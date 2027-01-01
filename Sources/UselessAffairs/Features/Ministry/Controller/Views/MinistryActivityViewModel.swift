import Foundation

/// A short edition of the order of business. Only confirmed entries belong here.
struct MinistryActivityViewModel: Encodable, Sendable {
    let timestamp: Int
    let next: Int
    let headline: String
    let current: SittingViewModel.Row?
    let gallery: CaseGalleryViewModel?
    let ballot: Ballot?
    let order: SittingViewModel.Row?
    let suspended: Bool
    let refreshAt: Int

    struct Ballot: Encodable, Sendable {
        let path: String
        let closing: String
        let stamp: String
    }

    init(_ board: SittingBoard, current entry: SittingBoard.Entry?, gallery: CaseGalleryViewModel?) {
        timestamp = Int(board.time)
        next = Int(board.current.next.start)
        current = entry.map { SittingViewModel.Row($0, now: board.time) }
        let announcement = SittingViewModel.announcement(for: board, active: current)
        suspended = announcement.treasuryNotice != nil
        headline = gallery?.state == "live" && !suspended
            ? "Parliamentary debate · Live" : announcement.headline
        self.gallery = gallery

        // Link to this exact ballot. A visitor returning to a stale tab must never
        // find a different set of candidates behind the same invitation.
        var refresh = next
        if let poll = board.openBallot, let day = poll.consultation {
            let row = SittingViewModel.Row(poll, now: board.time)
            ballot = Ballot(path: PublicRecordPath.consultation(day), closing: row.clock, stamp: row.stamp)
            refresh = min(refresh, Int(ceil(poll.date)))
        } else {
            ballot = nil
        }
        // A whole debate can fit between two normal refreshes. Match the
        // waiting room cadence only while admission or a live exchange is underway.
        if gallery?.state == "open" || gallery?.state == "live" {
            refresh = min(refresh, timestamp + 15)
        }
        refreshAt = min(refresh, gallery?.opensAt ?? next)

        // An appeal, clarification or review can be newer than the latest decree.
        // Keep its own anchor and leave the decree's figures attached to its case.
        if let decision = board.decisions.first, decision.procedure != .ordinary {
            order = SittingViewModel.Row(decision, now: board.time)
        } else {
            order = nil
        }
    }
}
