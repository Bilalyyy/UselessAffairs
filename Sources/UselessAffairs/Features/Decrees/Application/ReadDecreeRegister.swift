struct ReadDecreeRegister: Sendable {
    let reader: any PublishedDecreeReader
    let treasury: any CaseExpenditureReader

    func callAsFunction() async throws -> [PublishedDecree] {
        var decrees = try await reader.latest(limit: 20)
        let ids = decrees.compactMap(\.investigationID)
        // One batch for the public register. Older decrees without a journal
        // have no statement, which is different from a zero-cost ruling.
        let expenditures = try await treasury.expenditures(for: ids)
        for index in decrees.indices {
            if let id = decrees[index].investigationID {
                decrees[index].expenditure = expenditures[id]
            }
        }
        return decrees
    }
}
