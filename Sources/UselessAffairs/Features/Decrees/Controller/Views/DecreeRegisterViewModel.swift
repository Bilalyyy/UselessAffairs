struct DecreeRegisterViewModel: Encodable, Sendable {
    struct Entry: Encodable, Sendable {
        let reference: String
        let title: String
    }

    let entries: [Entry]
    let isEmpty: Bool

    init(_ decrees: [PublishedDecree]) {
        entries = decrees.map { Entry(reference: $0.reference, title: $0.title) }
        isEmpty = entries.isEmpty
    }
}
