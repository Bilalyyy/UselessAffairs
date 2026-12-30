import Foundation

struct ProceedingViewModel: Encodable, Sendable {
    let id: String
    let office: String
    var description: String?
    var button: String?
    let action: String?
    let reasonsHeading: String
    var dateTime: String?
    var appointment: String?
    var refresh: String?
    var status: String?
    var decision: String?
    var reason: String?
    var issue: String?
    var citations: [Citation] = []

    struct Citation: Encodable, Sendable {
        let label: String
        let text: String
        let path: String

        init(_ passage: ReviewPassage) {
            label = passage.reference + " · " + passage.label
            text = passage.text
            let section = String(passage.id.trimmingPrefix("related-"))
            let anchor: String = switch section {
            case "appeal", "appealReasons": "appeal"
            case "clarification", "clarificationReasons": "clarification"
            case "grounds": "grounds"
            case "reply": "reply"
            default: section.hasPrefix("ex-officio-") ? section : "ruling"
            }
            path = PublicRecordPath.decree(passage.publicationID) + "#" + anchor
        }
    }

    static func register(
        _ records: [CitizenProceeding], reviews: [RecordedReview] = [],
        publicationID: Int, accepting: Bool, now: Date
    ) -> [Self] {
        // A delayed hearing can close out of booking order. Keep the original
        // slot as a stable tie-breaker, with scheduled hearings after orders.
        var filed = reviews.map { ($0.recordedAt, Self(review: $0)) }
        var pending: [Self] = []
        for record in records.sorted(by: { $0.bookedFor < $1.bookedFor }) {
            let row = Self(motion: record.motion, publicationID: publicationID, record: record, now: now)
            if let date = record.closedAt {
                filed.append((date, row))
            } else {
                pending.append(row)
            }
        }
        var rows = filed.sorted { $0.0 < $1.0 }.map(\.1) + pending
        if accepting {
            for motion in CitizenMotion.allCases where !records.contains(where: { $0.motion == motion }) {
                rows.append(Self(motion: motion, publicationID: publicationID, record: nil, now: now))
            }
        }
        return rows
    }

    private init(review: RecordedReview) {
        id = review.anchor
        office = ReviewOrder.office
        action = nil
        reasonsHeading = "Reasons and passages cited"
        dateTime = review.recordedAt.ISO8601Format()
        appointment = "Recorded · " + review.recordedAt.formatted(Date.VerbatimFormatStyle.utcMinute) + " (UTC)"
        status = review.order.kind == .contradiction
            ? "Ex officio order · Contradiction" : "Ex officio order · Unintended consequence"
        issue = review.order.issue
        decision = review.order.decision
        reason = review.order.reason
        citations = review.order.citations.map(Citation.init)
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
            if Sitting.isOverdue(record.bookedFor, at: now.timeIntervalSince1970) {
                status = "Hearing delayed. Your place in the queue is preserved."
            } else if record.sealed {
                status = "Order sealed pending the close of the sitting"
            } else {
                status = record.calledIn == nil ? "Entered on the docket" : "Under deliberation"
            }
        }
    }
}
