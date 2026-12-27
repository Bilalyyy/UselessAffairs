struct DecreePage: Sendable {
    static let size = 5

    let number: Int
    let pageCount: Int
    let through: Int?
    let hasNewerPublications: Bool
    var entries: [PublishedDecree]
}

protocol DecreePageReader: Sendable {
    /// Keep the same upper publication bound across pages. Only the first
    /// page of an empty register can be empty. Missing pages return nil.
    func page(_ number: Int, through: Int?) async throws -> DecreePage?
}

struct ReadDecreeRegister: Sendable {
    let reader: any DecreePageReader
    let treasury: any CaseExpenditureReader

    func callAsFunction(page number: Int = 1, through: Int? = nil) async throws -> DecreePage? {
        guard var page = try await reader.page(number, through: through) else { return nil }
        let ids = page.entries.compactMap(\.investigationID)
        guard !ids.isEmpty else { return page }
        // Batch the displayed cases across both ledgers. Older decrees without a journal
        // have no statement, which is different from a zero-cost ruling.
        let expenditures = try await treasury.expenditures(for: ids)
        for index in page.entries.indices {
            if let id = page.entries[index].investigationID {
                page.entries[index].expenditure = expenditures[id]
            }
        }
        return page
    }
}
