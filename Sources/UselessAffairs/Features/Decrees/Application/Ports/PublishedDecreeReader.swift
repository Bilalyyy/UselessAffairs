struct PublishedDecree: Sendable, Equatable {
    let reference: String
    let title: String
    var content: Decree? = nil
    var expenditure: CaseExpenditure? = nil

    var investigationID: String? { content.map { Investigation.id(forConsultation: $0.day) } }
}

protocol PublishedDecreeReader: Sendable {
    /// Return public entries in reverse publication order.
    func latest(limit: Int) async throws -> [PublishedDecree]
}
