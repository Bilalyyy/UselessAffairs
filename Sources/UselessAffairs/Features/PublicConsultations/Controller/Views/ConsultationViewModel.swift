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

    let day: Int?
    let opens: String?
    let closes: String?
    let seconds: Int?
    let rejected: Int?
    let token: String?
    let voted: Bool
    let archive: [Int]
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

    init(poll: Consultation?, now: TimeInterval, token: String?, voted: Bool, archive: [Int]) {
        day = poll?.day
        self.token = token
        self.voted = voted
        self.archive = archive
        opens = poll.map { Date(timeIntervalSince1970: $0.opens).ISO8601Format() }
        closes = poll.map { Date(timeIntervalSince1970: $0.closes).ISO8601Format() }
        seconds = poll.map { Int(max(0, $0.closes - now).rounded(.up)) }
        let report = poll?.report(at: now)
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
        recommendation = report == nil ? nil : poll?.options.first?.question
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
