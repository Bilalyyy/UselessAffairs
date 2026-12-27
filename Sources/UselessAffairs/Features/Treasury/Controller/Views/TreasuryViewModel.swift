import Foundation

struct TreasuryViewModel: Encodable, Sendable {
    let navigation = SiteSection.treasury.navigation

    struct Line: Encodable, Sendable {
        let service: String
        let rate: String
        let authorized: String
        let committed: String
    }

    let month: String
    let lines: [Line]
    let authorized: String
    let committed: String

    init(_ statement: MonthlyStatement) {
        let period = statement.period.month
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        month = "\(calendar.monthSymbols[period % 100 - 1]) \(period / 100)"
        lines = [
            Line(service: "Ministerial deliberation", rate: ministerialAmount(TreasuryResource.deliberation.rate),
                 authorized: ministerialAmount(statement.deliberationCeiling),
                 committed: ministerialAmount(statement.expenditure.deliberations)),
            Line(service: "Documentary research", rate: ministerialAmount(TreasuryResource.search.rate),
                 authorized: ministerialAmount(statement.researchCeiling),
                 committed: ministerialAmount(statement.expenditure.searches))
        ]
        authorized = ministerialAmount(statement.authorized)
        committed = ministerialAmount(statement.expenditure.total)
    }
}
