struct PublishedDecree: Sendable, Equatable {
    let reference: String
    let title: String
}

protocol PublishedDecreeReader: Sendable {
    /// Return public entries in reverse publication order.
    func latest(limit: Int) async throws -> [PublishedDecree]
}
