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
        guard QuestionAssessment.isPlainText(url, maximumBytes: 512),
              let parts = URLComponents(string: url), parts.scheme == "https",
              let host = parts.host, host.contains("."), parts.user == nil, parts.password == nil,
              parts.port == nil, parts.fragment == nil else { return false }
        return QuestionAssessment.isPlainText(excerpt, maximumBytes: 360)
    }
}

struct WebFinding: Codable, Equatable, Sendable {
    let summary: String
    let citations: [Int]
}
