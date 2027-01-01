import Foundation

struct SittingViewModel: Encodable, Sendable {
    let navigation = SiteSection.sittings.navigation
    let metadata = PageMetadata("Order of business", description: "Follow current sittings, upcoming hearings and the latest ministerial decisions.", path: SiteSection.sittings.rawValue)
    let timestamp: Int
    let next: Int
    let headline: String
    let treasuryNotice: String?
    let current: [Row]
    let upcoming: [Row]
    let recent: [Row]
    let delayed: Bool

    init(_ board: SittingBoard) {
        let time = board.time
        timestamp = Int(time)
        next = Int(board.current.next.start)
        current = board.inSession.map { Row($0, now: time) }
        delayed = current.contains(where: \.late)
        recent = board.decisions.map { Row($0, now: time) }
        var schedule = board.upcoming
        var slot = board.current.next
        // Unassigned seats remain provisional. Never infer a winner or a future filing.
        for _ in 0..<4 {
            if !schedule.contains(where: { $0.date == slot.start }) {
                let label = switch slot.procedure.queue {
                case .citizen: "Appeal or request for clarification"
                case .minister: "Review of ministerial decisions"
                case nil: "Hearing of the winning matter"
                }
                schedule.append(.init(date: slot.start, procedure: slot.procedure, question: label, state: .provisional))
            }
            slot = slot.next
        }
        upcoming = schedule.sorted { $0.date < $1.date }.map { Row($0, now: time) }
        let active = board.featuredSitting.map { Row($0, now: time) }
        (headline, treasuryNotice) = Self.announcement(for: board, active: active)
    }

    // The homepage needs the same announcement without formatting an entire docket.
    static func announcement(for board: SittingBoard, active: Row?) -> (headline: String, treasuryNotice: String?) {
        if let release = board.deliberationsSuspendedUntil {
            let date = Date(timeIntervalSince1970: release.start)
            let midnight = release.indexToday == 0
            let hour = midnight ? "midnight" : date.formatted(Date.VerbatimFormatStyle.utcClock)
            let notice = midnight
                ? "The Ministry has exhausted its daily allowance for thought. The next convoy of funds is due at midnight UTC."
                : "The Minister has requested permission to think on credit. The Treasury declined without a second thought. The next instalment is due at \(hour) UTC."
            return ("New deliberations suspended until \(hour) UTC", notice)
        }
        if let active {
            return (active.kind + " · " + (active.late ? "Overrunning" : active.status), nil)
        }
        return (board.openBallot == nil ? "Between sittings" : "Public consultation · Voting open", nil)
    }

    struct Row: Encodable, Sendable {
        let stamp: String
        let clock: String
        let kind: String
        let question: String
        let status: String
        let path: String?
        let late: Bool
        let delay: Int

        init(_ item: SittingBoard.Entry, now: TimeInterval) {
            let date = Date(timeIntervalSince1970: item.date)
            stamp = date.ISO8601Format()
            let today = Int(now / 86_400) == Int(item.date / 86_400)
            clock = date.formatted(today ? Date.VerbatimFormatStyle.utcClock : .utcMinute)
            question = item.question
            delay = max(0, Int((now - item.date - Sitting.seconds) / 60))
            late = item.state != .issued && item.date + Sitting.seconds <= now
            let title = switch item.procedure {
            case .ordinary: "Ordinary proceedings"
            case .appeal: "Administrative appeal"
            case .clarification: "Request for clarification"
            case .exOfficio: "Ex officio review"
            }
            kind = item.state == .provisional && item.procedure.queue == .citizen ? "Citizen business" : title
            status = switch item.state {
            case .provisional: "Provisional"
            case .scheduled: item.date > now ? "Scheduled" : "Awaiting call"
            case .voting: "Vote now"
            case .referred: "File opened"
            case .examining: "Under examination"
            case .retry: "Awaiting resumption"
            case .sealed: item.procedure == .exOfficio ? "Under seal" : "Awaiting publication"
            case .issued: item.procedure == .ordinary ? "Read decree" : "Read order"
            }
            if let publication = item.publication {
                let anchor = switch item.procedure {
                case .ordinary: ""
                case .appeal, .clarification: "#" + item.procedure.rawValue
                case .exOfficio: item.revision.map { "#ex-officio-\($0)" } ?? ""
                }
                path = PublicRecordPath.decree(publication) + anchor
            } else {
                path = item.consultation.map { item.state == .voting ? "/consultations" : PublicRecordPath.consultation($0) }
            }
        }
    }
}
