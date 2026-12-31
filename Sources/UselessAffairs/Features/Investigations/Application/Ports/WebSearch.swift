import Foundation

protocol WebSearch: Sendable {
    func quota(timeout: Duration) async throws -> SearchQuota
    func search(_ query: String, timeout: Duration) async throws -> SearchEvidence
}

struct SearchEvidence: Codable, Equatable, Sendable {
    let retrievedAt: Date
    let sources: [SearchSource]
}

struct SearchSource: Codable, Equatable, Sendable {
    let url: String
    let excerpt: String

    var isValid: Bool {
        Self.citationURL(url) != nil && QuestionAssessment.isPlainText(excerpt, maximumBytes: 360)
    }

    // Apply the same policy at ingestion and when rendering stored links.
    static func citationURL(_ url: String) -> URL? {
        guard QuestionAssessment.isPlainText(url, maximumBytes: 512),
              let parts = URLComponents(string: url), parts.scheme == "https",
              let host = parts.host, host.contains("."), parts.user == nil, parts.password == nil,
              parts.port == nil, parts.fragment == nil else { return nil }
        return parts.url
    }
}

struct WebFinding: Codable, Equatable, Sendable {
    static func summaryLimit(forDecree: Bool) -> Int { forDecree ? 640 : 240 }
    static let argumentLimit = 480
    static let reasonTarget = 640
    static let reasonLimit = 1_000

    let summary: String
    let citations: [Int]
    // Older journals predate the separate public statement of reasons.
    var reason: String? = nil
    var position: Debate.Position? = nil
    // Older rulings predate the separate answer to the opposing argument.
    var reply: String? = nil

    // Historical rulings carried both arguments inline.
    var thesis: String? = nil
    var antithesis: String? = nil

    var arguments: Debate? {
        guard let thesis, let antithesis else { return nil }
        return Debate(thesis: thesis, antithesis: antithesis)
    }

    func argumentIssue(for investigation: Investigation, prepared: Debate? = nil) -> InvestigationProgress.EvidenceIssue? {
        guard investigation.ballotOnly == true else {
            return thesis == nil && antithesis == nil ? nil : .invalidArguments
        }
        if prepared != nil && (thesis != nil || antithesis != nil) { return .invalidArguments }
        guard let briefs = prepared ?? arguments, let reason, let reply else { return .missingArguments }
        return briefs.issue(for: investigation.question, additional: [summary, reason, reply])
    }

    static func validSummary(_ text: String, forDecree: Bool) -> Bool {
        let limit = summaryLimit(forDecree: forDecree)
        // A decree can use the full allowance even with multibyte characters.
        return QuestionAssessment.isPlainText(text, maximumBytes: forDecree ? 4 * limit : 480)
            && text.unicodeScalars.count <= limit && !text.contains("://")
    }
}

extension Debate {
    func issue(for question: String, additional: [String] = []) -> InvestigationProgress.EvidenceIssue? {
        if thesis.unicodeScalars.count > WebFinding.argumentLimit { return .thesisTooLong }
        if antithesis.unicodeScalars.count > WebFinding.argumentLimit { return .antithesisTooLong }
        let positions = [thesis, antithesis]
        guard positions.allSatisfy({
            QuestionAssessment.isPlainText($0, maximumBytes: 4 * WebFinding.argumentLimit)
                && !$0.contains("://") && !$0.contains("@")
        }) else { return .invalidArgumentText }
        // A change in punctuation cannot turn the question into an argument.
        let texts = positions + [question] + additional
        let keys = texts.map { text in
            text.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
        }
        guard !keys.contains("") else { return .invalidArgumentText }
        return Set(keys).count == keys.count ? nil : .repeatedArgument
    }
}
