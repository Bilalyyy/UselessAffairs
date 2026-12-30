struct DecreePage: Sendable {
    static let size = 5

    let number: Int
    let pageCount: Int
    let total: Int
    let through: Int?
    let hasNewerPublications: Bool
    var entries: [PublishedDecree]
    enum Proceeding: Sendable {
        case citizen(CitizenMotion, pending: Bool)
        case review(revision: Int)
    }
    var proceedings: [Int: [Proceeding]] = [:]
}

protocol DecreePageReader: Sendable {
    func publication(id: Int) async throws -> PublishedDecree?

    /// Keep the same upper publication bound across pages. Only the first
    /// page can be empty, including when no decrees match. Missing pages return nil.
    func page(_ number: Int, through: Int?, search: DecreeSearch?) async throws -> DecreePage?
}

struct ReadDecreeRegister: Sendable {
    let reader: any DecreePageReader
    let treasury: any CaseExpenditureReader

    func publication(id: Int) async throws -> PublishedDecree? {
        guard id > 0, var entry = try await reader.publication(id: id) else { return nil }
        if let caseID = entry.investigationID {
            entry.expenditure = try await treasury.expenditures(for: [caseID])[caseID]
        }
        return entry
    }

    func callAsFunction(
        page number: Int = 1, through: Int? = nil, search: DecreeSearch? = nil
    ) async throws -> DecreePage? {
        guard var page = try await reader.page(number, through: through, search: search) else { return nil }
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
