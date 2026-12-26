struct Investigation: Sendable {
    let question: String
    let source: String
    let names: [String]
}

struct HyphenRanking: Equatable, Sendable {
    let leaders: [String]
    let maximum: Int
}

enum InvestigationAction: String, Sendable {
    case countHyphens
    case conclude
}

struct InvestigationReport: Sendable {
    let ranking: HyphenRanking
    let actions: [InvestigationAction]
}
