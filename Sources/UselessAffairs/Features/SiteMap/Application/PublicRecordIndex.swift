/// Only identifiers from public ballots and the published register belong
/// in the sitemap. An editorial edition may never reach a public ballot.
protocol PublicRecordIndex: Sendable {
    func consultationDays(limit: Int) async throws -> [Int]
    func publicationIDs(limit: Int) async throws -> [Int]
}
