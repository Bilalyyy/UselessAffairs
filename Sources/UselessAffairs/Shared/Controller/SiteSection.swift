/// The active section follows the view, including archived consultation reports.
enum SiteSection: String, CaseIterable, Sendable {
    case decrees = "/"
    case consultations = "/consultations"
    case treasury = "/treasury"
    case ministry = "/ministry"

    struct Link: Encodable, Sendable {
        let path: String
        let label: String
        let current: Bool
    }

    private var label: String {
        switch self {
        case .decrees: "Decrees"
        case .consultations: "Consultations"
        case .treasury: "Treasury"
        case .ministry: "The Ministry"
        }
    }

    var navigation: [Link] {
        Self.allCases.map { Link(path: $0.rawValue, label: $0.label, current: $0 == self) }
    }
}
