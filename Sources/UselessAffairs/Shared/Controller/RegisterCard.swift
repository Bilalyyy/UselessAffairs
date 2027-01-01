import Foundation

struct RegisterCard: Encodable, Sendable {
    struct Link: Encodable, Sendable {
        let path: String
        let label: String
    }

    let reference: String
    let title: String
    let path: String
    let action: String
    let status: String
    let dateLabel: String
    let date: String?
    let timestamp: String?
    let replayLink: String?
    let related: [Link]

    init(
        reference: String, title: String, path: String, action: String, status: String,
        dateLabel: String, date: Date?, replayLink: String? = nil, related: [Link] = []
    ) {
        self.reference = reference
        self.title = title
        self.path = path
        self.action = action
        self.status = status
        self.dateLabel = dateLabel
        self.date = date?.formatted(Date.VerbatimFormatStyle.utcMinute)
        self.timestamp = date?.ISO8601Format()
        self.replayLink = replayLink
        self.related = related
    }
}
