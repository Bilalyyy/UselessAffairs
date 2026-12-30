import Foundation

struct CitizenProceedingViewModel: Encodable, Sendable {
    let id: String
    let office: String
    let description: String
    let button: String
    let action: String?
    let reasonsHeading: String
    var dateTime: String?
    var appointment: String?
    var refresh: String?
    var status: String?
    var decision: String?
    var reason: String?

    static func register(
        _ records: [CitizenProceeding], publicationID: Int, accepting: Bool, now: Date
    ) -> [Self] {
        // A delayed hearing can close out of booking order. Keep pending hearings
        // after the recorded decisions, then offer any motions not yet filed.
        let ordered = records.sorted { lhs, rhs in
            switch (lhs.closedAt, rhs.closedAt) {
            case let (a?, b?) where a != b: return a < b
            case (_?, nil): return true
            case (nil, _?): return false
            default: return lhs.bookedFor < rhs.bookedFor
            }
        }
        var rows = ordered.map { Self(motion: $0.motion, publicationID: publicationID, record: $0, now: now) }
        if accepting {
            for motion in CitizenMotion.allCases where !records.contains(where: { $0.motion == motion }) {
                rows.append(Self(motion: motion, publicationID: publicationID, record: nil, now: now))
            }
        }
        return rows
    }

    private init(motion: CitizenMotion, publicationID: Int, record: CitizenProceeding?, now: Date) {
        id = motion.rawValue
        office = motion.officeName
        switch motion {
        case .appeal:
            description = "Ask the Court to reconsider the ruling. The Court will examine what the Ministry took for granted."
            button = "File an appeal"
            reasonsHeading = "Reasons for the ruling"
        case .clarification:
            description = "Request a practical example of how the original decree applies. A prior failure to understand it is not required."
            button = "Request clarification"
            reasonsHeading = "Reasons for the clarification"
        }
        guard let record else {
            action = PublicRecordPath.decree(publicationID) + "/proceedings/" + id
            return
        }
        action = nil
        let date = record.closedAt ?? Date(timeIntervalSince1970: Sitting.start(of: record.bookedFor))
        let label = record.closedAt == nil ? "Scheduled" : "Recorded"
        dateTime = date.ISO8601Format()
        appointment = label + " · " + date.formatted(Date.VerbatimFormatStyle.utcMinute) + " (UTC)"
        if record.closedAt != nil {
            switch record.answer?.disposition {
            case .affirmed: status = "Original ruling affirmed"
            case .varied: status = "Original ruling varied"
            case .reversed: status = "Original ruling reversed"
            case .clarified: status = "Interpretation of the original decree"
            case nil: status = "Proceedings closed without an order. The decree remains on record."
            }
            decision = record.answer?.decision
            reason = record.answer?.reason
        } else {
            refresh = PublicRecordPath.decree(publicationID) + "#" + id
            if record.calledIn != nil {
                status = "Under deliberation"
            } else {
                status = Sitting.isOverdue(record.bookedFor, at: now.timeIntervalSince1970)
                    ? "Hearing delayed. Your place in the queue is preserved." : "Entered on the docket"
            }
        }
    }
}
