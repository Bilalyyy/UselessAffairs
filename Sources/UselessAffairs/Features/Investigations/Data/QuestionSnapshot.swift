import Crypto
import Foundation

enum QuestionSnapshot {
    /// Bind each case to the exact ordered evidence supplied by the operator.
    /// Adding missing observations creates a new snapshot and preserves the original.
    static func make(question: String, observations: [String]) throws -> Investigation {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard QuestionAssessment.isPlainText(text, maximumBytes: 480) else {
            throw InvestigationError.invalidQuestion
        }
        guard observations.count <= 500,
              observations.allSatisfy({ QuestionAssessment.isPlainText($0, maximumBytes: 128) }) else {
            throw InvestigationError.invalidObservations
        }
        let encoded = try JSONEncoder().encode([text] + observations)
        let digest = SHA256.hash(data: encoded).map { String(format: "%02x", $0) }.joined()
        return Investigation(
            id: "question-v1-\(digest)", question: text,
            source: observations.isEmpty ? "No observations supplied" : "Operator-supplied observations",
            observations: observations, method: .question
        )
    }
}
