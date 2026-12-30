import Foundation

struct CitizenProceedingViewModel: Encodable, Sendable {
    let id: String
    let office: String
    let description: String
    let button: String
    let action: String?
    var appointment: String?
    var refresh: String?
    var status: String?
    var decision: String?
    var reason: String?

    init(motion: CitizenMotion, publicationID: Int, record: CitizenProceeding?, accepting: Bool, now: Date) {
        id = motion.rawValue
        switch motion {
        case .appeal:
            office = "Court of Administrative Appeals"
            description = "Ask the Court to reconsider the ruling. The Court will examine what the Ministry took for granted."
            button = "File an appeal"
        case .clarification:
            office = "Office of Excessive Formalities"
            description = "Request a practical example of how the original decree applies. A prior failure to understand it is not required."
            button = "Request clarification"
        }
        action = record == nil && accepting ? PublicRecordPath.decree(publicationID) + "/proceedings/" + id : nil
        guard let record else { return }
        if let closed = record.closedAt {
            appointment = "Recorded · " + closed.formatted(Date.VerbatimFormatStyle.utcMinute) + " (UTC)"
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
            let deadline = Date(timeIntervalSince1970: Sitting.start(of: record.bookedFor))
            appointment = "Scheduled · " + deadline.formatted(Date.VerbatimFormatStyle.utcMinute) + " (UTC)"
            if record.calledIn != nil {
                status = "Under deliberation"
            } else {
                status = Sitting.isOverdue(record.bookedFor, at: now.timeIntervalSince1970)
                    ? "Hearing delayed. Your place in the queue is preserved." : "Entered on the docket"
            }
        }
    }
}
