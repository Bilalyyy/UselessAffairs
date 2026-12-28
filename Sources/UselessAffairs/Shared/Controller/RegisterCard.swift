import Foundation

struct RegisterCard: Encodable, Sendable {
    let reference: String
    let title: String
    let path: String
    let action: String
    let status: String
    let dateLabel: String
    let date: String?
    let timestamp: String?

    init(
        reference: String, title: String, path: String, action: String, status: String,
        dateLabel: String, date: Date?
    ) {
        self.reference = reference
        self.title = title
        self.path = path
        self.action = action
        self.status = status
        self.dateLabel = dateLabel
        self.date = date?.formatted(Date.VerbatimFormatStyle.utcMinute)
        self.timestamp = date?.ISO8601Format()
    }
}
