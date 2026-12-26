enum InvestigationObjection: String, Codable, Sendable {
    case excludedTypographicHyphens
}

struct Investigation: Codable, Sendable {
    // Keep the original SQLite snapshot key for existing cases.
    private enum CodingKeys: String, CodingKey {
        case id, question, source, objection, method
        case observations = "names"
    }

    let id: String
    let question: String
    let source: String
    let observations: [String]
    // Missing method identifies snapshots created before mission dispatch.
    var method: InvestigationMethod? = nil
    var objection: InvestigationObjection? = nil
}

struct Ranking: Codable, Equatable, Sendable {
    let leaders: [String]
    let maximum: Int
}

enum InvestigationAction: String, Codable, Sendable {
    case assessQuestion
    case tallyCategories
    case inspectNames
    case countHyphens
    case compareHyphens
    case conclude
    case withhold

    var usesTool: Bool {
        switch self {
        case .tallyCategories, .inspectNames, .countHyphens, .compareHyphens: true
        case .assessQuestion, .conclude, .withhold: false
        }
    }
}

struct InvestigationReport: Sendable {
    let investigation: Investigation
    let progress: InvestigationProgress
    let previousStepCount: Int
}
