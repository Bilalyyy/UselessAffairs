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
    let isIndex: Bool
    let awaitingBallot: Bool
    let day: Int?
    let opening: String?
    let openedOn: String?
    let closedOn: String?
    let deadline: String?
    let proceedings: CaseProgressViewModel?
    let featured: RegisterCard?
    let seconds: Int?
    let rejected: Int?
    let token: String?
    let voted: Bool
    let archive: [RegisterCard]
    let pagination: RegisterPagination?
    let latestArchive: String?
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

    init(poll: Consultation?, now: TimeInterval, token: String?, voted: Bool, archive: ConsultationPage,
         replayLinks: [Int: String] = [:], proceedings: CaseProgressViewModel? = nil,
         featured: ConsultationListing? = nil, isIndex: Bool = false) {
        day = poll?.day
        self.isIndex = isIndex
        awaitingBallot = isIndex && poll?.isOpen(at: now) != true
        self.token = token
        self.voted = voted
        self.featured = featured.map { RegisterCard($0) }
        self.archive = archive.entries.map { RegisterCard($0, replayLink: replayLinks[$0.day]) }
        let index = SiteSection.consultations.rawValue
        let path = isIndex ? index : poll.map { PublicRecordPath.consultation($0.day) } ?? index
        let anchor = "#consultation-register"
        pagination = RegisterPagination(
            label: "Consultation pages", number: archive.number, pageCount: archive.pageCount, through: archive.through
        ) { number, bound in
            SiteSection.register(at: path, page: number, through: bound) + anchor
        }
        latestArchive = archive.number > 1 || archive.hasNewer ? path + anchor : nil
        let start = poll.map { Date(timeIntervalSince1970: $0.opens) }
        let end = poll.map { Date(timeIntervalSince1970: $0.closes) }
        opening = start?.ISO8601Format()
        deadline = end?.ISO8601Format()
        openedOn = start == end ? nil : start?.formatted(Date.VerbatimFormatStyle.utcMinute)
        closedOn = end?.formatted(Date.VerbatimFormatStyle.utcMinute)
        seconds = poll.map { Int(max(0, $0.closes - now).rounded(.up)) }
        let report = poll?.report(at: now)
        if isIndex, archive.number > 1 {
            metadata = PageMetadata(
                "Consultation register · Page \(archive.number)",
                description: "Browse previous consultations, selected matters and electoral integrity reports.",
                path: SiteSection.register(at: index, page: archive.number)
            )
        } else if let poll, let closedOn {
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
        self.proceedings = proceedings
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
    init(_ listing: ConsultationListing, replayLink: String? = nil) {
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
            dateLabel: dateLabel, date: Date(timeIntervalSince1970: listing.closes), replayLink: replayLink
        )
    }
}
