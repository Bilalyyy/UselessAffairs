/// The active section follows the view, including archived consultation reports.
enum SiteSection: String, CaseIterable, Sendable {
    case ministry = "/"
    case consultations = "/consultations"
    case decrees = "/decrees"
    case treasury = "/treasury"

    static func consultation(_ day: Int) -> String {
        "\(consultations.rawValue)/\(day)"
    }

    static func decree(_ publicationID: Int) -> String {
        "\(decrees.rawValue)/\(publicationID)"
    }

    static func register(page: Int? = nil, through: Int? = nil) -> String {
        let parameters = [page.map { "page=\($0)" }, through.map { "through=\($0)" }].compactMap { $0 }
        guard !parameters.isEmpty else { return decrees.rawValue }
        return decrees.rawValue + "?" + parameters.joined(separator: "&")
    }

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
        Self.navigation(current: self)
    }

    // Footer pages have no active item in the main navigation.
    static func navigation(current: SiteSection? = nil) -> [Link] {
        allCases.map { Link(path: $0.rawValue, label: $0.label, current: $0 == current) }
    }
}
