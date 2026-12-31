import Foundation

/// The active section follows the view, including archived consultation reports.
enum SiteSection: String, CaseIterable, Sendable {
    case ministry = "/"
    case sittings = "/sittings"
    case consultations = "/consultations"
    case decrees = "/decrees"
    case treasury = "/treasury"

    static func register(
        at path: String = SiteSection.decrees.rawValue, page: Int? = nil, through: Int? = nil, search: String? = nil
    ) -> String {
        var parameters = [page.map { "page=\($0)" }, through.map { "through=\($0)" }].compactMap { $0 }
        // Escape form delimiters, including literal plus signs decoded as spaces by Vapor.
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        if let value = search?.addingPercentEncoding(withAllowedCharacters: allowed) {
            parameters.append("q=" + value)
        }
        guard !parameters.isEmpty else { return path }
        return path + "?" + parameters.joined(separator: "&")
    }

    struct Link: Encodable, Sendable {
        let path: String
        let label: String
        let current: Bool
        let sessionOnly: Bool
    }

    private var label: String {
        switch self {
        case .sittings: "Sittings"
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
        allCases.map { Link(path: $0.rawValue, label: $0.label, current: $0 == current, sessionOnly: $0 == .sittings) }
    }
}
