/// Public orders share a plain-text contract regardless of the issuing office.
enum OrderText {
    static let decisionLimit = WebFinding.summaryLimit(forDecree: true)
    static let reasonLimit = WebFinding.reasonLimit

    static func isValid(_ text: String, limit: Int) -> Bool {
        QuestionAssessment.isPlainText(text, maximumBytes: 4 * limit) && text.unicodeScalars.count <= limit
            && text.contains(where: \.isLetter) && !text.contains("://") && !text.contains("@")
            && !text.lowercased().contains("www.") && !text.contains("<") && !text.contains(">")
    }
}
