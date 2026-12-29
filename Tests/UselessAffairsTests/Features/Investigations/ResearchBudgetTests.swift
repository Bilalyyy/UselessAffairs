import Fluent
import Foundation
import Testing
import VaporTesting
@testable import UselessAffairs

struct ResearchBudgetTests {
    private func period(_ day: String) throws -> BudgetPeriod {
        let date = try Date(day + "T12:00:00Z", strategy: .iso8601)
        return BudgetPeriod(date)
    }

    @Test func allocationProtectsReserveAndDoesNotRefundStaleUsage() throws {
        let first = try period("2028-02-01")
        let last = try period("2028-02-29")
        var budget = ResearchBudget()
        try budget.start(first)
        #expect(budget.remaining(first) == 0)
        let quota = try SearchQuota(limit: 1000, used: 320, keyLimit: nil, keyUsed: 0)
        budget.reconcile(quota)
        #expect(budget.remaining(first) == 20)
        try budget.reserveSearch(first)
        budget.reconcile(quota)
        #expect(budget.remaining(first) == 19)
        budget.reconcile(try SearchQuota(limit: 1000, used: 899, keyLimit: nil, keyUsed: 0))
        #expect(budget.remaining(first) == 0)
        try budget.start(last)
        #expect(budget.remaining(last) == 1)
        try budget.reserveSearch(last)
        #expect(throws: InvestigationError.searchBudgetExceeded) { try budget.reserveSearch(last) }
        #expect(throws: InvestigationError.invalidQuota) { try budget.start(first) }
    }

    @Test func keyAndIncludedCreditsAreBothCeilings() throws {
        #expect(try SearchQuota(limit: 1000, used: 10, keyLimit: 25, keyUsed: 22).available == 3)
        #expect(try SearchQuota(limit: 1000, used: 900, keyLimit: nil, keyUsed: 0).available == 0)
        #expect(try SearchQuota(limit: 4000, used: 0, keyLimit: nil, keyUsed: 0).available == 900)
        #expect(throws: InvestigationError.invalidQuota) {
            try SearchQuota(limit: 1000, used: -1, keyLimit: nil, keyUsed: 0)
        }
    }

    @Test func lastSharedCreditAndCheckpointCommitTogether() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let date = try Date("2027-01-31T12:00:00Z", strategy: .iso8601)
            let store = FluentInvestigationStore(database: app.db, now: { date.timeIntervalSince1970 })
            let quota = try SearchQuota(limit: 1000, used: 899, keyLimit: nil, keyUsed: 0)
            let assessment = QuestionAssessment(verdict: .admit, reason: "Ceremonial.", tools: [.searchWeb])
            let step = InvestigationStep.assessed(assessment, hasObservations: false)
            var sessions: [InvestigationSession] = []
            for id in ["a", "b"] {
                let seed = Investigation(id: id, question: "Hats?", source: "Test", observations: [],
                                         method: .question, webEnabled: true)
                let session = try await store.acquire(seed)
                try await store.save(.init(steps: [step]), in: session)
                let available = try await store.reconcile(quota, in: session)
                #expect(available == 1)
                sessions.append(session)
            }
            let progress = InvestigationProgress(steps: [step, .requested("hat etiquette")])
            let accepted = try await withThrowingTaskGroup(of: Bool.self) { group in
                for session in sessions {
                    group.addTask {
                        do {
                            try await store.save(progress, in: session)
                            return true
                        } catch InvestigationError.searchBudgetExceeded { return false }
                    }
                }
                var count = 0
                for try await result in group where result { count += 1 }
                return count
            }
            #expect(accepted == 1)
            let journal = try await TreasuryEntryRecord.query(on: app.db).all()
            #expect(journal.count == 1)
            #expect(journal.first?.amount == 2_500)
            let records = try await InvestigationRecord.query(on: app.db).all()
            #expect(records.flatMap { $0.progress.queries }.count == 1)
            let reopened = FluentInvestigationStore(database: app.db, now: { date.timeIntervalSince1970 })
            let remaining = try await reopened.reconcile(quota, in: sessions[0])
            #expect(remaining == 0)
            let next = FluentInvestigationStore(database: app.db, now: { date.timeIntervalSince1970 + 86400 })
            let fresh = try await next.acquire(sessions[0].investigation)
            let reset = try await next.reconcile(.init(limit: 1000, used: 0, keyLimit: nil, keyUsed: 0), in: fresh)
            #expect(reset == 900 / 28)
        }
    }

    @Test func modelCallsResetDailyWithoutRefundingSettledCalls() throws {
        var ledger = ResearchBudget()
        try ledger.start(period("2027-01-01"))
        for _ in 0..<1_000 { try ledger.reserveModelCall() }
        #expect(throws: InvestigationError.modelBudgetExceeded) { try ledger.reserveModelCall() }
        try ledger.start(period("2027-01-02"))
        try ledger.reserveModelCall()
        #expect(ledger.modelCallsToday == 1)
    }
}
