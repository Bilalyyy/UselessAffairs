import Foundation

struct SittingViewModel: Encodable, Sendable {
    let navigation = SiteSection.sittings.navigation
    let metadata = PageMetadata("Order of business", description: "Follow current sittings, upcoming hearings and the latest ministerial decisions.", path: SiteSection.sittings.rawValue)
    let timestamp: Int
    let next: Int
    let headline: String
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
        if let active = current.first {
            headline = active.kind + " · " + (active.late ? "Overrunning" : active.status)
        } else if upcoming.contains(where: { $0.voting }) {
            headline = "Public consultation · Voting open"
        } else {
            headline = "Between sittings"
        }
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
        let voting: Bool

        init(_ item: SittingBoard.Entry, now: TimeInterval) {
            let date = Date(timeIntervalSince1970: item.date)
            stamp = date.ISO8601Format()
            let full = date.formatted(Date.VerbatimFormatStyle.utcMinute)
            clock = Int(now / 86_400) == Int(item.date / 86_400) ? String(full.suffix(5)) : full
            question = item.question
            delay = max(0, Int((now - item.date - Sitting.seconds) / 60))
            late = item.state != .issued && item.date + Sitting.seconds <= now
            voting = item.state == .voting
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
