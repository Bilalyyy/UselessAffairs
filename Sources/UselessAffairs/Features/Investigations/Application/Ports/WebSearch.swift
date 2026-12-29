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

    static func validSummary(_ text: String) -> Bool {
        QuestionAssessment.isPlainText(text, maximumBytes: 480)
            && text.unicodeScalars.count <= summaryLimit && !text.contains("://")
    }
}
