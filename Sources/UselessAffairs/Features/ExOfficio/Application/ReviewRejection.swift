/// Only these local codes may cross the retry boundary. Never send a rejected
/// response, an exception message or a private dismissal back to the model.
enum ReviewRejection: String, Codable, ModelRequestFailure {
    case invalidTool, outputLimit, invalidDismissal
    case citationCount, unknownPassage, duplicatePassage, missingPrimary, supersededRuling
    case invalidIssue, invalidDecision, invalidReason, repeatedText

    var permitsFallback: Bool { true }
}
