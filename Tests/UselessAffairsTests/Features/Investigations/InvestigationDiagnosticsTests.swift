import Fluent
import Foundation
import Testing
import VaporTesting
@testable import UselessAffairs

struct InvestigationDiagnosticsTests {
    private struct PrivateFailure: Error {
        let message: String
    }

    @Test func onlySafeCodesAreStoredAndTheOriginalErrorSurvivesAnUnavailableJournal() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let log = FluentInvestigationDiagnostics(database: app.db)
            let diagnostics = InvestigationDiagnostics(record: log.record)
            await #expect(throws: PrivateFailure.self) {
                try await diagnostics.observe(.search, step: 4, action: .searchWeb) {
                    throw PrivateFailure(message: "private provider response")
                }
            }
            let row = try #require(try await InvestigationIncidentRecord.query(on: app.db).first())
            #expect(row.cause == "unknown")
            #expect(row.stage == "search")
            #expect(row.action == "searchWeb")
            #expect(row.day == nil && row.planner == nil)
            #expect(row.step == 4 && row.recordedAt > 0)

            await log.record(.init(stage: .determination, step: 5), error: ConnectorError.outputLimitReached)
            let truncated = try await InvestigationIncidentRecord.query(on: app.db).sort(\.$id, .descending).first()
            #expect(truncated?.cause == "outputLimitReached")

            let migration = CreateInvestigationIncidents()
            try await migration.revert(on: app.db)
            await #expect(throws: ConnectorError.gatewayStatus(503)) {
                try await diagnostics.observe(.quota) { throw ConnectorError.gatewayStatus(503) }
            }
            try await migration.prepare(on: app.db)
            #expect(try await InvestigationIncidentRecord.query(on: app.db).count() == 0)
        }
    }

    @Test func aRejectionNamesTheRuleWithoutCopyingTheEvidence() {
        let screening = SearchEvidence(retrievedAt: Date(), sources: [
            .init(url: "https://example.org/a", excerpt: "First")
        ])
        let progress = InvestigationProgress(steps: [.requested("first lead"), .received(screening)])
        let cases: [(InvestigationStep, InvestigationProgress.EvidenceIssue)] = [
            (.requested("FIRST LEAD?"), .repeatedQuery),
            (.requested("https://example.org"), .invalidQuery),
            (.inconclusive(""), .invalidReason),
            (.cited(.init(summary: "Same", citations: [1], reason: "Same")), .repeatedSummary),
            (.cited(.init(summary: "Decision", citations: [1], reason: "Reason")), .invalidPosition),
            (.cited(.init(summary: "Decision", citations: [2], reason: "Reason", position: .thesis)), .unknownCitation),
            (.cited(.init(summary: "Decision", citations: [1, 1], reason: "Reason", position: .thesis)), .duplicateCitation)
        ]
        for (step, issue) in cases {
            #expect(progress.evidenceIssue(for: step, requiresInquiry: true) == issue)
            #expect(!progress.acceptsWebEvidence(step, requiresInquiry: true))
        }
    }

    @Test func decreeLengthIsIndependentOfFactualSummariesAndExplanations() {
        let progress = InvestigationProgress.pending
        func issue(_ order: String) -> InvestigationProgress.EvidenceIssue? {
            let finding = WebFinding(summary: order, citations: [], reason: "A duty can end.",
                                     position: .thesis, reply: "Time may continue alone.")
            return progress.evidenceIssue(for: .cited(finding), requiresInquiry: true)
        }
        let order = String(repeating: "時", count: 640)
        #expect(issue(order) == nil)
        #expect(issue(order + "a") == .invalidSummary)
        #expect(issue("   ") == .invalidSummary)
        #expect(issue("See https://example.org") == .invalidSummary)
        #expect(WebFinding.validSummary(String(repeating: "a", count: 240), forDecree: false))
        #expect(!WebFinding.validSummary(String(repeating: "a", count: 241), forDecree: false))
    }

    @Test func reasonsDistinguishFormattingLengthAndContentFailuresWithoutLoggingTheText() {
        let progress = InvestigationProgress(steps: [
            .requested("evidence"), .received(.init(retrievedAt: Date(), sources: [
                .init(url: "https://example.org/a", excerpt: "Documentary evidence")
            ]))
        ])
        func issue(_ reason: String, reply: String? = nil) -> InvestigationProgress.EvidenceIssue? {
            let finding = WebFinding(summary: "Granted.", citations: [1], reason: reason,
                                     position: reply == nil ? nil : .thesis, reply: reply)
            return progress.evidenceIssue(for: .cited(finding), requiresInquiry: reply != nil)
        }
        let limit = String(repeating: "é", count: WebFinding.reasonLimit)
        #expect(issue(limit) == nil)
        #expect(issue(limit + "a") == .reasonTooLong)
        #expect(issue("Distinct.", reply: limit) == nil)
        #expect(issue("Distinct.", reply: limit + "a") == .replyTooLong)
        #expect(issue("  ") == .emptyReason)
        #expect(issue("Secret\u{0}text") == .reasonContainsControls)
        #expect(issue("See https://example.org") == .reasonContainsURL)
        #expect(issue("Granted.") == .repeatedSummary)
        #expect(issue("Evidence.", reply: "Evidence.") == .repeatedArgument)
        #expect(issue("Evidence.", reply: "https://example.org") == .reasonContainsURL)
    }

    @Test func reorderedSearchesAreDetectedWithoutInvalidatingOldJournals() {
        let first = "humming during professional conference call meeting etiquette"
        let second = "conference call etiquette humming professional meetings"
        let progress = InvestigationProgress(steps: [.requested(first), .received(nil)])
        #expect(progress.repeatsResearch(second))
        #expect(progress.repeatsResearch("Professional conference call etiquette: humming meeting"))
        #expect(!progress.repeatsResearch("conference call etiquette humming professional meetings muted microphone"))
        #expect(!progress.repeatsResearch("conference call etiquette humming professional meetings 2026"))
        #expect(!progress.repeatsResearch("conference call etiquette not humming professional meetings"))
        #expect(progress.acceptsWebEvidence(.requested(second), requiresInquiry: true))
    }

    @Test func aReversedJourneyIsANewLead() {
        let progress = InvestigationProgress(steps: [.requested("buses from London to Oxford"), .received(nil)])
        #expect(!progress.repeatsResearch("buses from Oxford to London"))
        #expect(progress.evidenceIssue(for: .requested("Buses from London to Oxford?"), requiresInquiry: true) == .repeatedQuery)
    }

    @Test func retentionRemovesOnlyOldIncidents() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            var log = FluentInvestigationDiagnostics(database: app.db)
            log.logger.logLevel = .error
            for step in 1...(FluentInvestigationDiagnostics.retention + 1) {
                await log.record(.init(stage: .planning, step: step), error: ConnectorError.invalidToolCall)
            }
            let rows = try await InvestigationIncidentRecord.query(on: app.db).sort(\.$id).all()
            #expect(rows.count == FluentInvestigationDiagnostics.retention)
            #expect(rows.first?.step == 2)
            #expect(rows.last?.cause == "invalidToolCall")
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 0)
        }
    }
}
