struct PublishedDecree: Sendable, Equatable {
    let publicationID: Int
    let reference: String
    let title: String
    let content: Decree?
    var expenditure: CaseExpenditure?

    static func reference(for day: Int) -> String { "MUA-DEC-\(day)" }

    init(publicationID: Int, reference: String, title: String, content: Decree?) {
        self.publicationID = publicationID
        self.reference = reference
        self.title = title
        // Keep a title-only listing if the snapshot would link to a different case.
        self.content = content.flatMap { reference == Self.reference(for: $0.day) ? $0 : nil }
    }

    var investigationID: String? { content.map { Investigation.id(forConsultation: $0.day) } }
}

protocol PublishedDecreeReader: Sendable {
    /// Return public entries in reverse publication order.
    func latest(limit: Int) async throws -> [PublishedDecree]
}
