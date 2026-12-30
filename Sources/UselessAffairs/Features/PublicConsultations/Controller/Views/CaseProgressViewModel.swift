import Foundation

/// The rail marks the most recent milestone. Neither time nor money spent
/// predicts how close the Minister is to reaching a decision.
struct CaseProgressViewModel: Encodable {
    enum Milestone: String, CaseIterable {
        case selection = "Selection"
        case referral = "Referral"
        case inquiry = "Inquiry"
        case decree = "Decree"
    }

    struct Step: Encodable {
        let label: String
        let current: Bool
    }

    let status: String
    let day: Int
    let pending: Bool
    let suspended: Bool
    let steps: [Step]
    let note: String?
    let decreeLink: String?
    let decreeReference: String?

    init(_ state: ConsultationCaseStatus, day: Int, alternate: Bool = Bool.random(), now: Double? = nil) {
        self.day = day
        let milestone: Milestone
        let message: String?
        switch state {
        case .awaitingReferral:
            milestone = .selection
            status = "Awaiting referral to the Directorate of Investigations"
            message = alternate ? "The file is waiting for a file number."
                             : "The matter has been placed at the head of the appropriate queue."
        case .referred(let activity, let pause):
            milestone = activity == nil ? .referral : .inquiry
            status = switch pause {
            case nil: "Under examination by the Directorate of Investigations"
            case .dailyAllowance, .sittingAllowance: "Deliberations suspended by the Treasury"
            default: "Examination adjourned pending the next sitting"
            }
            message = Self.minute(activity, pause: pause, alternate: alternate)
        case .suspended(let examined):
            milestone = examined ? .inquiry : .referral
            status = "Proceedings suspended pending administrative review"
            message = "The file has been placed in the safekeeping of the Ministry. The Ministry remains at work."
        case .sealed:
            milestone = .inquiry
            status = "Decree sealed pending the close of the sitting"
            message = "The decision has been reached. The appointed hour has not."
        case .published:
            milestone = .decree
            status = "Decree published"
            message = nil
        }
        steps = Milestone.allCases.map { Step(label: $0.rawValue, current: $0 == milestone) }
        if case .suspended = state { suspended = true } else { suspended = false }
        pending = milestone != .decree && !suspended
        if pending, let now, Sitting.isOverdue(day, at: now) {
            note = "The sitting has overrun. The delay has been entered in the minutes." + (message.map { " " + $0 } ?? "")
        } else {
            note = message
        }
        if case .published(let id) = state {
            decreeLink = PublicRecordPath.decree(id)
            decreeReference = PublishedDecree.reference(for: day)
        } else {
            decreeLink = nil
            decreeReference = nil
        }
    }

    private static func minute(_ activity: TreasuryResource?, pause: ConsultationCaseStatus.Pause?,
                               alternate: Bool) -> String {
        switch pause {
        case .sittingAllowance(let release):
            "The next instalment is due at " +
                Date(timeIntervalSince1970: release.start).formatted(Date.VerbatimFormatStyle.utcClock) +
                " UTC. The file has been instructed to wait."
        case .dailyAllowance:
            alternate ? "Today’s appropriation is exhausted. The next convoy of funds is due at midnight UTC."
                      : "The Treasury has closed the purse until midnight UTC. Deliberations on credit are prohibited."
        case .rateLimit:
            alternate ? "The Ministry has been asked to make fewer requests per minute. It will comply at intervals."
                      : "The Ministry has exceeded the permitted frequency of enquiries. A period of silence is in force."
        case .duplicateSearch:
            alternate ? "The proposed enquiry was found in the file. A second copy has been declined."
                      : "The Ministry has declined to ask a question it has already asked."
        case .proceduralReview:
            alternate ? "The request was returned for want of the proper form."
                      : "The latest instruction was found procedurally inadmissible."
        case .nextSitting:
            alternate ? "The file retains its place in the queue during the recess."
                      : "Proceedings have paused. The matter remains officially unresolved."
        case nil:
            switch activity {
            case .search:
                alternate ? "The Bureau has called for further particulars."
                          : "An enquiry has been made outside the building."
            case .deliberation:
                alternate ? "The Minister is considering whether further consideration is warranted."
                          : "The matter is receiving the full weight of ministerial indecision."
            case nil:
                alternate ? "A file has been opened. Its contents are now a matter of record."
                          : "The Directorate has taken formal custody of the question."
            }
        }
    }
}
