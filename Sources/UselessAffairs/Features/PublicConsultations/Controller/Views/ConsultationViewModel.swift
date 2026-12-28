import Foundation

struct ConsultationViewModel: Encodable {
    let navigation = SiteSection.consultations.navigation

    struct Option: Encodable {
        let id: Int
        let question: String
        let fictionalExhibit: String?
        let admission: String?
        let votes: Int?
        let flagged: Int?
    }

    let metadata: PageMetadata
    let day: Int?
    let opening: String?
    let openedOn: String?
    let closedOn: String?
    let deadline: String?
    let caseStatus: String?
    let decreeLink: String?
    let decreeReference: String?
    let seconds: Int?
    let rejected: Int?
    let token: String?
    let voted: Bool
    let archive: [RegisterCard]
    let options: [Option]
    let appeals: Int
    let recalls: Int
    let winner: String?
    let recommendation: String?
    let reason: String?
    let accepted: Int?
    let received: Int?
    let duplicates: Int?
    let invalid: Int?
    let unusual: Int?
    let margin: Int?
    let sensitivity: String?

    init(poll: Consultation?, now: TimeInterval, token: String?, voted: Bool, archive: [ConsultationListing],
         status: ConsultationCaseStatus? = nil) {
        day = poll?.day
        self.token = token
        self.voted = voted
        self.archive = archive.map(RegisterCard.init)
        let start = poll.map { Date(timeIntervalSince1970: $0.opens) }
        let end = poll.map { Date(timeIntervalSince1970: $0.closes) }
        opening = start?.ISO8601Format()
        deadline = end?.ISO8601Format()
        openedOn = start == end ? nil : start?.formatted(Date.VerbatimFormatStyle.utcMinute)
        closedOn = end?.formatted(Date.VerbatimFormatStyle.utcMinute)
        seconds = poll.map { Int(max(0, $0.closes - now).rounded(.up)) }
        let report = poll?.report(at: now)
        if let poll, let closedOn {
            let number = "Consultation No. \(poll.day)"
            metadata = PageMetadata(
                report.map { "\($0.winner.question) · \(number)" } ?? number,
                description: report == nil
                    ? "Vote on the matters submitted to the Ministry. Voting closes on \(closedOn) UTC."
                    : "Read the official count and electoral integrity report for \(number), including the selected matter and recorded irregularities.",
                path: PublicRecordPath.consultation(poll.day)
            )
        } else {
            metadata = PageMetadata(
                "Public consultations", description: "Follow the Ministry’s public ballots and electoral integrity reports.",
                path: "/consultations"
            )
        }
        let routes = poll?.options.compactMap(\.admission) ?? []
        appeals = routes.count { $0 == .appeal }
        recalls = routes.count - appeals
        rejected = report == nil ? nil : (poll?.duplicates ?? 0) + (poll?.invalid ?? 0)
        options = (poll?.options ?? []).sorted { $0.question < $1.question }.map { option in
            let route: String? = switch option.admission {
            case .appeal: "Admitted on appeal · Documentary evidence pending"
            case .recall(let day, _): "Recalled from the National Reserve · Second and final candidacy · Consultation No. \(day)"
            case nil: nil
            }
            let nomination = option.foundingReference.map { "Founding Commission · Motion No. \($0)" }
            let admission = [nomination, route].compactMap { $0 }.joined(separator: " · ")
            return Option(id: option.id, question: option.question, fictionalExhibit: option.fictionalExhibit,
                          admission: admission.isEmpty ? nil : admission,
                          votes: report == nil ? nil : poll?.counts[option.id, default: 0],
                          flagged: report == nil ? nil : poll?.flagged[option.id, default: 0])
        }
        winner = report?.winner.question
        if let report, let first = poll?.options.first, first.id != report.winner.id {
            recommendation = first.question
        } else {
            recommendation = nil
        }
        let disposition = report == nil ? nil : status
        caseStatus = switch disposition {
        case .awaitingReferral: "Awaiting referral to the Directorate of Investigations"
        case .underExamination: "Under examination by the Directorate of Investigations"
        case .pending: "Examination adjourned pending the next sitting"
        case .published: "Decree published"
        case nil: nil
        }
        if case .published(let id) = disposition, let day {
            let reference = PublishedDecree.reference(for: day)
            decreeReference = reference
            decreeLink = PublicRecordPath.decree(id)
        } else {
            decreeReference = nil
            decreeLink = nil
        }
        reason = report?.reason
        accepted = report?.accepted
        duplicates = report == nil ? nil : poll?.duplicates
        invalid = report == nil ? nil : poll?.invalid
        received = report.map { $0.accepted + (poll?.duplicates ?? 0) + (poll?.invalid ?? 0) }
        unusual = report?.unusual
        margin = report?.margin
        sensitivity = report.map {
            $0.sensitive ? "Removing all flagged ballots would change the selected matter."
                         : "Removing all flagged ballots would leave the selection unchanged."
        }
    }
}

private extension RegisterCard {
    init(_ listing: ConsultationListing) {
        let title: String
        let status: String
        let dateLabel: String
        let action: String
        switch listing.result {
        case .open(let count):
            title = "Which matter should the Ministry investigate next?"
            status = "Voting open · \(count) proposals"
            dateLabel = "Closes"
            action = "View ballot"
        case .closed(let winner, let votes):
            dateLabel = "Closed"
            title = winner
            status = votes == 1 ? "1 valid ballot" : "\(votes) valid ballots"
            action = "View report"
        case .direct(let winner):
            dateLabel = "Selected"
            title = winner
            status = "Direct ministerial selection"
            action = "View report"
        }
        self.init(
            reference: "Consultation No. \(listing.day)", title: title,
            path: PublicRecordPath.consultation(listing.day), action: action, status: status,
            dateLabel: dateLabel, date: Date(timeIntervalSince1970: listing.closes)
        )
    }
}
