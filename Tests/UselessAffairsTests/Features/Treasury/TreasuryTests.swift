import Fluent
import Foundation
import Testing
import VaporTesting
@testable import UselessAffairs

struct TreasuryTests {
    private func prepare(_ app: Application) async throws {
        try await configure(app)
        try await app.autoMigrate()
    }

    @Test func monthlyAuthorityRespectsLeapYearAndResearchReserve() throws {
        let date = try Date("2028-02-29T23:59:59Z", strategy: .iso8601)
        let zero = ServiceTotal(units: 0, amount: 0)
        let spent = ServiceExpenditure(narration: zero, publications: zero, openings: zero, ballots: zero,
                                       deliberations: zero, parliament: zero, refinement: zero, searches: zero)
        let statement = MonthlyStatement(period: BudgetPeriod(date), expenditure: spent)
        #expect(statement.deliberationCeiling == 29 * 1_000 * 1_000)
        #expect(statement.researchCeiling == 900 * 2_500)
        #expect(statement.authorizedResearch == 31_250_000)
        #expect(TreasuryViewModel(statement).month == "February 2028")
        #expect(TreasuryViewModel(statement).divisions.compactMap(\.authorized) == ["M$ 31,250,000"])
    }

    @Test func deteriorationPartitionsTheMonthlyModelAllowanceAtThePostedRate() async throws {
        try await withApp(configure: prepare) { app in
            let date = try Date("2026-12-31T23:59:59Z", strategy: .iso8601)
            let period = BudgetPeriod(date)
            let treasury = FluentTreasury(database: app.db)
            let id = Investigation.id(forConsultation: period.sitting.id)
            let office = "refinement-\(period.day)"
            let postings: [TreasuryPosting] = [
                .init(investigationID: id, phase: .selection, resource: .deliberation, slot: 1),
                .init(investigationID: id, phase: .parliament, resource: .deliberation, slot: 2),
                .init(investigationID: office, phase: .refinement, resource: .deliberation, slot: 3),
                .init(investigationID: id, phase: .investigation, resource: .search, slot: 1)
            ]
            for posting in postings {
                try await treasury.post(posting, period: period, at: date.timeIntervalSince1970)
            }
            let historical = try #require(try await TreasuryEntryRecord.query(on: app.db)
                .filter(\.$phase == .refinement).first())
            historical.amount = 800
            try await historical.update(on: app.db)

            let read = ReadMonthlyStatement(reader: treasury)
            let statement = try await read(at: date)
            let spent = statement.expenditure
            #expect(spent.deliberations == ServiceTotal(units: 3, amount: 2_800))
            #expect(spent.ministerialDeliberations == ServiceTotal(units: 1, amount: 1_000))
            #expect(spent.parliament == ServiceTotal(units: 1, amount: 1_000))
            #expect(spent.refinement == ServiceTotal(units: 1, amount: 800))
            #expect(spent.research == 5_300 && spent.total == 5_300)
            #expect(CaseExpenditure(try await treasury.journal(for: id)).total == 4_500)
            let division = try #require(TreasuryViewModel(statement).divisions.last)
            #expect(division.lines.map(\.committed) == ["M$ 1,000", "M$ 1,000", "M$ 800", "M$ 2,500"])
            #expect(division.committed == "M$ 5,300")
            let january = try await read(at: date.addingTimeInterval(1))
            #expect(january.expenditure.refinement == ServiceTotal(units: 0, amount: 0))
        }
    }

    @Test func mixedParliamentaryJournalsKeepOriginalRatesAndDoNotAbsorbGazetteCalls() async throws {
        try await withApp(configure: prepare) { app in
            let now = Date()
            let period = BudgetPeriod(now)
            let day = period.sitting.id
            let id = Investigation.id(forConsultation: day)
            let treasury = FluentTreasury(database: app.db)
            let legacy = "parliament-\(day)"
            let gazette = "gazette-\(day)"
            let entries: [(String, ExpenditurePhase)] = [
                (id, .selection), (legacy, .communications), (gazette, .communications), (id, .parliament)
            ]
            for (index, entry) in entries.enumerated() {
                let posting = TreasuryPosting(investigationID: entry.0, phase: entry.1,
                                              resource: .deliberation, slot: index + 1)
                try await treasury.post(posting, period: period, at: now.timeIntervalSince1970)
            }
            let old = try #require(try await TreasuryEntryRecord.query(on: app.db)
                .filter(\.$investigationID == legacy).first())
            old.amount = 800
            try await old.update(on: app.db)

            let journal = try await treasury.journal(for: id)
            #expect(journal.reservations.map(\.phase) == [.selection, .parliament, .parliament])
            #expect(journal.reservations.map(\.number) == [1, 2, 3])
            let cases = try await treasury.expenditures(for: [id, id, legacy, gazette])
            #expect(cases[legacy] == nil)
            #expect(try await treasury.expenditures(for: [legacy])[legacy]?.parliament == 800)
            #expect(cases[id] == CaseExpenditure(journal))
            #expect(cases[id]?.parliament == 1_800)
            #expect(cases[id]?.total == 2_800)
            #expect(cases[gazette]?.parliament == nil)
            #expect(cases[gazette]?.total == 1_000)
            let statement = try await ReadMonthlyStatement(reader: treasury)(at: now)
            let spent = statement.expenditure
            #expect(spent.ministerialDeliberations == ServiceTotal(units: 2, amount: 2_000))
            #expect(spent.parliament == ServiceTotal(units: 2, amount: 1_800))
            #expect(spent.total == 3_800)
            let html = try await app.testing().sendRequest(.GET, "/treasury").body.string
            #expect(html.contains("Parliamentary proceedings"))
            #expect(html.contains("M$ 1,800") && html.contains("M$ 3,800"))
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 4)
        }
    }

    @Test func aParliamentPrefixAloneDoesNotIdentifyASitting() async throws {
        try await withApp(configure: prepare) { app in
            let now = Date()
            let period = BudgetPeriod(now)
            let treasury = FluentTreasury(database: app.db)
            let identifiers = ["parliament-news", "parliament-42", "parliament-0\(period.sitting.id)"]
            for (index, id) in identifiers.enumerated() {
                let posting = TreasuryPosting(investigationID: id, phase: .communications,
                                              resource: .deliberation, slot: index + 1)
                try await treasury.post(posting, period: period, at: now.timeIntervalSince1970)
            }
            let spent = try await treasury.expenditure(in: period)
            #expect(spent.parliament.units == 0)
            #expect(spent.ministerialDeliberations.amount == 3_000)
            let totals = try await treasury.expenditures(for: identifiers)
            #expect(totals.count == identifiers.count)
            #expect(totals.values.allSatisfy { $0.parliament == nil })
        }
    }

    @Test func monthFollowsTheReservationWhileTheJournalFollowsTheCase() async throws {
        try await withApp(configure: prepare) { app in
            let before = try Date("2026-12-31T23:59:59Z", strategy: .iso8601)
            let after = before.addingTimeInterval(1)
            let december = FluentInvestigationStore(database: app.db, now: { before.timeIntervalSince1970 })
            let january = FluentInvestigationStore(database: app.db, now: { after.timeIntervalSince1970 })
            let session = try await december.acquire(.sample)
            let cap = ModelUsage(tokens: 500, microUSD: 0)
            let settled = ModelUsage(tokens: 125, microUSD: 0)
            try await december.updateUsage(from: .zero, to: cap, in: session)
            try await january.updateUsage(from: cap, to: settled, in: session)
            try await january.updateUsage(from: settled, to: cap, in: session)
            await #expect(throws: InvestigationError.leaseLost) {
                try await january.updateUsage(from: settled, to: cap, in: session)
            }
            let treasury = FluentTreasury(database: app.db)
            let journal = try await treasury.journal(for: session.investigation.id)
            #expect(journal.reservations.map(\.number) == [1, 2])
            #expect(journal.reservations.map(\.recordedAt) == [before, after])
            #expect(journal.reservations.map(\.amount) == [1_000, 1_000])
            #expect(CaseExpenditure(journal).total == 2_000)
            let statement = ReadMonthlyStatement(reader: treasury)
            #expect(try await statement(at: before).expenditure.total == 1_000)
            #expect(try await statement(at: after).expenditure.total == 1_000)
        }
    }

    @Test func civicPostingsKeepTheirMonthAndOriginalTariffAcrossReplays() async throws {
        try await withApp(configure: prepare) { app in
            let before = try Date("2026-12-31T23:59:59Z", strategy: .iso8601)
            let after = before.addingTimeInterval(1)
            let treasury = FluentTreasury(database: app.db)
            let id = Investigation.id(forConsultation: 42)
            try await treasury.post(.opening, for: id, at: before)
            // Simulate a prior tariff. The journal amount is authoritative.
            try await CivicChargeRecord.query(on: app.db).set(\.$amount, to: 475).update()
            try await treasury.post(.counting(accepted: 7), for: id, at: after)
            do {
                try await treasury.post(.opening, for: id, at: after)
                Issue.record("A second opening charge was accepted.")
            } catch {
                #expect((error as? any DatabaseError)?.isConstraintFailure == true)
            }
            let december = try await treasury.expenditure(in: BudgetPeriod(before))
            let january = try await treasury.expenditure(in: BudgetPeriod(after))
            #expect(december.openings == ServiceTotal(units: 1, amount: 475))
            #expect(january.ballots == ServiceTotal(units: 7, amount: 70))
            #expect(december.total + january.total == 545)
            #expect(try await treasury.expenditures(for: [id])[id]?.total == 545)
            #expect(try await ResearchBudgetRecord.query(on: app.db).count() == 0)
        }
    }

    @Test func migrationKeepsExistingDebitsAndDoesNotInventHistory() async throws {
        try await withApp(configure: { app in
            try await configure(app)
            try await CreateResearchBudgets().prepare(on: app.db)
        }) { app in
            let instant = Date(timeIntervalSince1970: 1_800_000_000)
            let period = BudgetPeriod(instant)
            let previous = ResearchBudgetRecord()
            previous.id = period.month
            previous.ledger = ResearchBudget(day: period.day, available: 100, searchesToday: 2, modelCallsToday: 7)
            try await previous.create(on: app.db)
            try await CreateTreasuryEntries().prepare(on: app.db)
            try await CreateCivicCharges().prepare(on: app.db)
            let treasury = FluentTreasury(database: app.db)
            #expect(try await treasury.expenditure(in: period).total == 0)
            try await sqliteTransaction(on: app.db) { db in
                _ = try await updateBudget(on: db, timestamp: instant.timeIntervalSince1970, .editorialCall(day: 20833))
            }
            let row = try #require(try await TreasuryEntryRecord.query(on: app.db).first())
            #expect(row.slot == 8)
            #expect(row.number == 1)
            #expect(row.amount == 1_000)
            // The first reservation appears immediately, without importing earlier quota usage.
            let statement = try await ReadMonthlyStatement(reader: treasury)(at: instant)
            #expect(TreasuryViewModel(statement).committed == "M$ 1,000")
            #expect(try await ResearchBudgetRecord.find(period.month, on: app.db)?.ledger.available == 100)
        }
    }

    @Test func abortedTransactionRollsBackThePostingAndQuotaTogether() async throws {
        enum Failure: Error { case checkpoint }
        try await withApp(configure: prepare) { app in
            await #expect(throws: Failure.checkpoint) {
                try await sqliteTransaction(on: app.db) { db -> Void in
                    try await updateBudget(on: db, timestamp: 1_800_000_000, .editorialCall(day: 20833))
                    throw Failure.checkpoint
                }
            }
            let postings = try await TreasuryEntryRecord.query(on: app.db).count()
            let budgets = try await ResearchBudgetRecord.query(on: app.db).count()
            #expect(postings == 0)
            #expect(budgets == 0)
        }
    }

    @Test func reusedQuotaSlotCannotChargeAnotherCaseOrAdvanceItsCheckpoint() async throws {
        try await withApp(configure: prepare) { app in
            let moment: TimeInterval = 1_800_000_000
            let period = BudgetPeriod(Date(timeIntervalSince1970: moment))
            let treasury = FluentTreasury(database: app.db)
            // Simulate an older quota ledger restored against a newer journal.
            try await treasury.post(
                .init(investigationID: "previous", phase: .investigation, resource: .deliberation, slot: 1),
                period: period, at: moment
            )
            let store = FluentTopicStore(database: app.db, now: { moment })
            let edition = TopicEdition(day: Int(moment / 86_400))
            do {
                _ = try await store.reserve(edition)
                Issue.record("A previously committed slot was reused.")
            } catch {
                #expect((error as? any DatabaseError)?.isConstraintFailure == true)
            }
            let recorded = try await TreasuryEntryRecord.query(on: app.db).count()
            let budgets = try await ResearchBudgetRecord.query(on: app.db).count()
            let editions = try await TopicRecord.query(on: app.db).count()
            #expect(recorded == 1)
            #expect(budgets == 0)
            #expect(editions == 0)
        }
    }

    @Test func publicStatementOnlyExposesAggregatesAndUsesRecordedRates() async throws {
        try await withApp(configure: prepare) { app in
            let now = Date()
            let period = BudgetPeriod(now)
            let entry = TreasuryEntryRecord()
            entry.investigationID = "private-case-name"
            entry.month = period.month
            entry.day = period.day
            entry.recordedAt = now.timeIntervalSince1970
            entry.phase = .investigation
            entry.resource = .search
            entry.slot = 1
            entry.number = 1
            entry.amount = 2_345
            try await entry.create(on: app.db)
            let treasury = FluentTreasury(database: app.db)
            let totals = try await treasury.expenditures(for: [entry.investigationID])
            let recorded = try #require(totals[entry.investigationID])
            #expect(recorded.searches == ServiceTotal(units: 1, amount: 2_345))
            #expect(recorded.deliberations == ServiceTotal(units: 0, amount: 0))
            #expect(recorded.total == 2_345)
            let client = try app.testing()
            try await client.test(.GET, "/treasury", afterResponse: { response async in
                let html = response.body.string
                #expect(response.status == .ok)
                #expect(html.contains("Ministerial Dollars"))
                #expect(html.contains("General Administration"))
                #expect(html.contains("Public Consultation"))
                #expect(html.contains("Research &amp; Investigation"))
                #expect(html.contains("As incurred"))
                #expect(html.contains("1 unit · Current rate M$ 2,500"))
                #expect(!html.contains("1 × M$ 2,500"))
                #expect(html.contains("M$ 2,345"))
                #expect(!html.contains("private-case-name"))
                #expect(!html.contains("USD"))
            })
            for path in ["/treasury", "/treasury/private-case-name"] {
                try await client.test(.POST, path, afterResponse: { response async in
                    #expect(response.status == .notFound || response.status == .methodNotAllowed)
                })
            }
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 1)
            #expect(try await ResearchBudgetRecord.query(on: app.db).count() == 0)
        }
    }
}
