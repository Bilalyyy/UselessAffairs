import Foundation

struct TreasuryViewModel: Encodable, Sendable {
    let metadata = PageMetadata(
        "Treasury", description: "Review the monthly appropriations and recorded commitments of the Ministry in Ministerial Dollars.",
        path: "/treasury"
    )
    let navigation = SiteSection.treasury.navigation

    struct Line: Encodable, Sendable {
        let service: String
        let basis: String
        let authorized: String?
        let committed: String

        init(_ name: String, rate: Int, usage: ServiceTotal, authorized: Int? = nil) {
            service = name
            let units = usage.units.formatted(.number.locale(Locale(identifier: "en_US")))
            let current = ministerialAmount(rate)
            if usage.matches(rate: rate) {
                basis = "\(units) × \(current)"
            } else {
                let noun = usage.units == 1 ? "unit" : "units"
                basis = "\(units) \(noun) · Current rate \(current)"
            }
            self.authorized = authorized.map(ministerialAmount)
            committed = ministerialAmount(usage.amount)
        }
    }

    struct Division: Encodable, Sendable {
        let name: String
        let lines: [Line]
        let authorized: String?
        let committed: String
    }

    let sharedAuthority: String
    let month: String
    let divisions: [Division]
    let committed: String

    init(_ statement: MonthlyStatement) {
        let period = statement.period.month
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        month = "\(calendar.monthSymbols[period % 100 - 1]) \(period / 100)"
        sharedAuthority = ministerialAmount(statement.deliberationCeiling)
        let spent = statement.expenditure
        divisions = [
            Division(name: "General Administration", lines: [
                Line("Official publication", rate: CivicService.publication.rate, usage: spent.publications),
                Line("Parliamentary narration (CPU seconds)", rate: CivicService.narration.rate, usage: spent.narration)
            ], authorized: nil, committed: ministerialAmount(spent.administration)),
            Division(name: "Public Consultation", lines: [
                Line("Electoral administration", rate: CivicService.opening.rate, usage: spent.openings),
                Line("Ballot counting", rate: CivicService.counting.rate, usage: spent.ballots)
            ], authorized: nil, committed: ministerialAmount(spent.consultation)),
            Division(name: "Research & Investigation", lines: [
                Line("Ministerial deliberation", rate: TreasuryResource.deliberation.rate,
                     usage: spent.ministerialDeliberations),
                Line("Parliamentary proceedings", rate: TreasuryResource.deliberation.rate, usage: spent.parliament),
                Line("Institutional deterioration", rate: TreasuryResource.deliberation.rate, usage: spent.refinement),
                Line("Documentary research", rate: TreasuryResource.search.rate, usage: spent.searches,
                     authorized: statement.researchCeiling)
            ], authorized: ministerialAmount(statement.authorizedResearch), committed: ministerialAmount(spent.research))
        ]
        committed = ministerialAmount(spent.total)
    }
}
