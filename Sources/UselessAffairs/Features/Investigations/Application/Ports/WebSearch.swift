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
    static let summaryLimit = 240
    static let reasonLimit = 640

    let summary: String
    let citations: [Int]
    // Older journals predate the separate public statement of reasons.
    var reason: String? = nil
    var position: Debate.Position? = nil
    // Older rulings predate the separate answer to the opposing argument.
    var reply: String? = nil

    // Only newly elected questions need a pair of arguments in the ruling.
    var thesis: String? = nil
    var antithesis: String? = nil

    var arguments: Debate? {
        guard let thesis, let antithesis else { return nil }
        return Debate(thesis: thesis, antithesis: antithesis)
    }

    func validArguments(for investigation: Investigation) -> Bool {
        guard investigation.ballotOnly == true else { return thesis == nil && antithesis == nil }
        guard let arguments, let reason, let reply else { return false }
        let positions = [arguments.thesis, arguments.antithesis]
        guard positions.allSatisfy({ Self.validSummary($0) && !$0.contains("@") }) else { return false }
        // A punctuation change cannot turn the question into an argument,
        // or the same argument into an opposing view.
        let texts = positions + [investigation.question, summary, reason, reply]
        let keys = texts.map { text in
            text.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
        }
        return !keys.contains("") && Set(keys).count == keys.count
    }

    static func validSummary(_ text: String) -> Bool {
        QuestionAssessment.isPlainText(text, maximumBytes: 480)
            && text.unicodeScalars.count <= summaryLimit && !text.contains("://")
    }
}
