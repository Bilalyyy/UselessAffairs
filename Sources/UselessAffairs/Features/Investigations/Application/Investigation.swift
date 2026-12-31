enum InvestigationObjection: String, Codable, Sendable {
    case excludedTypographicHyphens
}

/// Competing arguments, never verified facts.
struct Debate: Codable, Equatable, Sendable {
    enum Position: String, Codable, CaseIterable, Sendable {
        case thesis, antithesis, alternative, open
    }

    let thesis: String
    let antithesis: String
}

struct Investigation: Codable, Equatable, Sendable {
    // Known before the ballot opens, regardless of the eventual winner.
    static func id(forConsultation day: Int) -> String { "consultation-\(day)" }

    // A delayed wake can handle an older edition. Apply the interval in both
    // directions using the stable consultation key, independent of execution time.
    static let abstentionInterval = 30
    static func sessionID(_ id: String) -> Int? {
        guard let day = consultationID(id), Sitting.isSession(day) else { return nil }
        return day
    }

    private static func consultationID(_ id: String) -> Int? {
        let prefix = "consultation-"
        guard id.hasPrefix(prefix), let day = Int(id.dropFirst(prefix.count)), day >= 0,
              id == Self.id(forConsultation: day) else { return nil }
        return day
    }

    var consultationDay: Int? { Self.consultationID(id).map(Sitting.day(of:)) }

    // Only daily editions lack a calendar index. Include the actual day of
    // cutover in case its original ballot also left a question open.
    var neighbouringConsultations: [String] {
        guard let day = consultationDay else { return [] }
        let radius = Self.abstentionInterval - 1
        return (-radius...radius).compactMap { offset in
            let (other, overflow) = day.addingReportingOverflow(offset)
            guard !overflow else { return nil }
            let neighbour = Self.id(forConsultation: other)
            return neighbour == id ? nil : neighbour
        }
    }

    // Keep the original SQLite snapshot key for existing cases.
    private enum CodingKeys: String, CodingKey {
        case id, question, source, objection, method, webEnabled, debate, ballotOnly
        case observations = "names"
    }

    let id: String
    let question: String
    let source: String
    let observations: [String]
    // Missing method identifies snapshots created before mission dispatch.
    var method: InvestigationMethod? = nil
    var webEnabled: Bool? = nil
    var debate: Debate? = nil
    // Existing ballots carry their original opposing briefs. New elections
    // let the investigator develop both positions after hearing the evidence.
    var ballotOnly: Bool? = nil
    var isDebate: Bool { debate != nil || ballotOnly == true }
    var objection: InvestigationObjection? = nil
}

struct Ranking: Codable, Equatable, Sendable {
    let leaders: [String]
    let maximum: Int
}

enum InvestigationAction: String, Codable, Sendable {
    case searchWeb, recordSearch, prepareDebate, citeSources
    case assessQuestion
    case tallyCategories
    case inspectNames
    case countHyphens
    case compareHyphens
    case conclude
    case withhold

    var usesTool: Bool {
        switch self {
        case .searchWeb, .tallyCategories, .inspectNames, .countHyphens, .compareHyphens: true
        case .recordSearch, .prepareDebate, .citeSources, .assessQuestion, .conclude, .withhold: false
        }
    }
}

struct InvestigationReport: Sendable {
    let investigation: Investigation
    let progress: InvestigationProgress
    let previousStepCount: Int
}
