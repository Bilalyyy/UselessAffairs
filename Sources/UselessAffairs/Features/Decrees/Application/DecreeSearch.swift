import Foundation

struct DecreeSearch: Sendable {
    // HTML maxlength counts UTF-16 code units.
    static let maximumLength = 100
    private enum ValidationError: Error { case invalidQuery }

    let terms: [Substring]
    var text: String { terms.joined(separator: " ") }

    /// An absent or blank query selects the ordinary register.
    init?(_ input: String?) throws {
        guard let input else { return nil }
        guard input.utf16.count <= Self.maximumLength,
              input.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw ValidationError.invalidQuery
        }
        terms = input.split(whereSeparator: \.isWhitespace)
        guard !terms.isEmpty else { return nil }
    }
}
