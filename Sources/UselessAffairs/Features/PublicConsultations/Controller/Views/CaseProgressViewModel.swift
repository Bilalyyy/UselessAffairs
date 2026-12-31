import Foundation

/// The rail marks the most recent milestone. Neither time nor money spent
/// predicts how close the Minister is to reaching a decision.
struct CaseProgressViewModel: Encodable {
    enum Milestone: String, CaseIterable {
        case selection = "Selection"
        case referral = "Referral"
        case inquiry = "Inquiry"
        case decree = "Decree"

        // A refresh can skip a milestone. Only attest to the handoff or
        // examination itself, never to a particular tool call or outcome.
        var record: String? {
            switch self {
            case .selection: "Matter selected for examination"
            case .referral: "File referred to the Directorate of Investigations"
            case .inquiry: "Examination concluded by the Directorate of Investigations"
            case .decree: nil
            }
        }
    }

    struct Step: Encodable {
        let label: String
        let current: Bool
        let record: String?
    }

    struct Timing: Encodable {
        let label: String
        let at: Int
        var elapsed = false
    }

    let status: String
    let day: Int
    let pending: Bool
    let suspended: Bool
    let sealed: Bool
    let steps: [Step]
    let notes: [String]
    let timestamp: Int
    let timing: Timing?
    let gallery: CaseGalleryViewModel?
    let decreeLink: String?
    let decreeReference: String?

    init(_ state: ConsultationCaseStatus, day: Int, now: TimeInterval, gallery: CaseGalleryViewModel? = nil) {
        self.day = day
        self.gallery = gallery
        timestamp = Int(now)
        let milestone: Milestone
        let late = Sitting.isOverdue(day, at: now)
        let delay = late ? Timing(label: "Administrative delay", at: Int(SittingClock(day).publication), elapsed: true) : nil
        sealed = state == .sealed
        switch state {
        case .awaitingReferral:
            milestone = .selection
            status = "Awaiting referral to the Directorate of Investigations"
            timing = delay
            notes = [
                "The file is waiting for a file number.",
                "The matter has been placed at the head of the appropriate queue.",
                "The Directorate has been notified of its impending notification."
            ]
        case .referred(let activity, let pause, let review):
            milestone = activity == nil ? .referral : .inquiry
            switch pause {
            case .dailyAllowance:
                status = "Deliberations suspended by the Treasury"
                timing = Timing(label: "Appropriations expected in", at: (timestamp / 86_400 + 1) * 86_400)
            case .sittingAllowance(let release):
                status = "Deliberations suspended by the Treasury"
                timing = Timing(label: "Appropriations expected in", at: Int(release.start))
            default:
                status = pause == nil ? "Under examination by the Directorate of Investigations"
                                      : "Examination adjourned pending the next sitting"
                timing = delay ?? review.flatMap { time in
                    guard time > now, let at = Int(exactly: time.rounded(.up)) else { return nil }
                    // Avoid two nearly identical countdowns before visitors can take their seats.
                    if let opening = gallery?.opensAt, at >= opening, time <= SittingClock(day).examination { return nil }
                    return Timing(label: "Next review in", at: at)
                }
            }
            notes = Self.minutes(activity, pause: pause)
        case .suspended(let examined):
            milestone = examined ? .inquiry : .referral
            status = "Proceedings suspended pending administrative review"
            timing = nil
            notes = ["The file has been placed in the safekeeping of the Ministry. The Ministry remains at work."]
        case .sealed:
            milestone = .inquiry
            status = late ? "Decree sealed pending publication" : "Decree sealed pending the close of the sitting"
            timing = delay ?? (Sitting.isSession(day)
                ? Timing(label: "Scheduled publication in", at: Int(SittingClock(day).publication)) : nil)
            notes = late ? [
                "The sitting has overrun. The delay has been entered in the minutes.",
                "The decree is ready. Its release is still working its way through the building."
            ] : [
                "The decision has been reached. The appointed hour has not.",
                "The seal is drying at the prescribed administrative speed.",
                "The Clerk is under strict instructions to let the clock finish first."
            ]
        case .published:
            milestone = .decree
            status = "Decree published"
            timing = nil
            notes = []
        }
        let confirmed = Milestone.allCases.prefix { $0 != milestone }
        steps = Milestone.allCases.map {
            Step(label: $0.rawValue, current: $0 == milestone, record: confirmed.contains($0) ? $0.record : nil)
        }
        if case .suspended = state { suspended = true } else { suspended = false }
        pending = milestone != .decree && !suspended
        if case .published(let id) = state {
            decreeLink = PublicRecordPath.decree(id)
            decreeReference = PublishedDecree.reference(for: day)
        } else {
            decreeLink = nil
            decreeReference = nil
        }
    }

    private static func minutes(_ activity: TreasuryResource?, pause: ConsultationCaseStatus.Pause?) -> [String] {
        switch pause {
        case .sittingAllowance(let release):
            let hour = Date(timeIntervalSince1970: release.start).formatted(Date.VerbatimFormatStyle.utcClock)
            return [
                "The next instalment is due at \(hour) UTC. The file has been instructed to wait.",
                "The Minister has applied for an advance of one thought. The Treasury has declined."
            ]
        case .dailyAllowance:
            return [
                "Today’s appropriation is exhausted. The next convoy of funds is due at midnight UTC.",
                "The Treasury has closed the purse until midnight UTC. Deliberations on credit are prohibited."
            ]
        case .rateLimit:
            return [
                "The Ministry has been asked to make fewer requests per minute. It will comply at intervals.",
                "The Ministry has exceeded the permitted frequency of enquiries. A period of silence is in force."
            ]
        case .duplicateSearch:
            return [
                "The proposed enquiry was found in the file. A second copy has been declined.",
                "The Ministry has declined to ask a question it has already asked."
            ]
        case .proceduralReview:
            return [
                "The request was returned for want of the proper form.",
                "The latest instruction was found procedurally inadmissible."
            ]
        case .nextSitting:
            return [
                "The file retains its place in the queue during the recess.",
                "No further action is required until further action is required."
            ]
        case nil:
            switch activity {
            case .search:
                return [
                    "The Bureau has called for further particulars.",
                    "An enquiry has been made outside the building.",
                    "The Ministry is considering whether the particulars are sufficiently particular."
                ]
            case .deliberation:
                return [
                    "The Minister is considering whether further consideration is warranted.",
                    "The matter is receiving the full weight of ministerial indecision.",
                    "The question remains open for the express purpose of closing it."
                ]
            case nil:
                return [
                    "A file has been opened. Its contents are now a matter of record.",
                    "The Directorate has taken formal custody of the question.",
                    "The Ministry is observing a mandatory period of reflection."
                ]
            }
        }
    }
}
