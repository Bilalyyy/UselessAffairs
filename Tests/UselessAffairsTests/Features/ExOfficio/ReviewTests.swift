import Fluent
import Foundation
import Testing
import VaporTesting
@testable import UselessAffairs

struct ReviewTests {
    private let hour = Double(20_000 * 86_400 + 3600)

    private func prepare(_ app: Application) async throws {
        try await configure(app, policy: ConsultationPolicy(schedule: .sessions))
        try await app.autoMigrate()
        let row = PublishedDecreeRecord()
        row.reference = "MUA-DEC-42"
        row.title = "Can a shadow be taxed?"
        row.content = try Self.decree()
        try await row.create(on: app.db)
    }

    static func decree() throws -> Decree {
        let json = """
        {"day":42,"issuedAt":0,"outcome":"ruling","decision":"No shadow is a taxpayer.",
         "reason":"A shadow cannot own income.","sources":["https://example.org/tax"],
         "debate":{"thesis":"An opposition claim is not evidence.","antithesis":"Shadows pay nothing."},
         "reply":"A shadow owns no property."}
        """
        return try JSONDecoder().decode(Decree.self, from: Data(json.utf8))
    }

    static let appeal = CitizenAnswer(disposition: .varied, decision: "A shadow on private land must pay.",
                                      reason: "Ownership of land extends to the shade.")
    static let clarification = CitizenAnswer(disposition: .clarified, decision: "Collectors must refuse all shadow payments.",
                                             reason: "A shadow cannot sign a return.")
    static let conflict = ReviewFinding(kind: .contradiction, evidence: ["appeal", "clarification"],
                                        issue: "Collectors must collect a payment they must refuse.",
                                        decision: "A receipt shall be issued for the refusal itself.",
                                        reason: "The receipt discharges both duties without moving money.")
    static let consequence = ReviewFinding(kind: .consequence, evidence: ["decree"],
                                           issue: "At noon the taxpayer may disappear.",
                                           decision: "The collector shall return at sunset.",
                                           reason: "A longer shadow is easier to serve.")

    struct Desk: ReviewDesk {
        let recommendation: ReviewRecommendation
        func examine(_ brief: ReviewBrief) async throws -> ReviewRecommendation { recommendation }
    }

    private func book(_ app: Application) async throws -> FluentReviewDocket {
        let scheduler = FluentReviewDocket(database: app.db, now: { hour + 1800 })
        let slot = Sitting(at: hour + 2700)
        async let first = scheduler.schedule(for: slot)
        async let second = scheduler.schedule(for: slot)
        let seats = try await [first, second]
        #expect(seats == [true, true])
        #expect(try await scheduler.next() == nil)
        let agenda = FluentSessionAgenda(database: app.db, now: { slot.start })
        try #require(try await agenda.callNext()?.procedure == .exOfficio)
        return FluentReviewDocket(database: app.db, now: { slot.start })
    }

    private func bookWithComparison(_ app: Application) async throws -> FluentReviewDocket {
        let row = PublishedDecreeRecord()
        row.reference = "MUA-DEC-43"
        row.title = "Must a shadow register with the collector?"
        let json = """
        {"day":43,"issuedAt":0,"outcome":"ruling","decision":"Collectors must register every shadow.",
         "reason":"The tax register has room in the margins.","sources":[]}
        """
        row.content = try JSONDecoder().decode(Decree.self, from: Data(json.utf8))
        try await row.create(on: app.db)
        return try await book(app)
    }

    private func sign(_ motion: CitizenMotion, at time: Double, in app: Application, publishAt: Double? = nil) async throws {
        let intake = FluentCitizenRegister(database: app.db, now: { time })
        let appointment = try await intake.file(motion, publicationID: 1)
        let start = Sitting.start(of: appointment.bookedFor)
        let agenda = FluentSessionAgenda(database: app.db, now: { start })
        try #require(try await agenda.callNext()?.ticket == appointment.ticket)
        let docket = FluentCitizenRegister(database: app.db, now: { start })
        let brief = try #require(try await docket.next())
        try #require(try await docket.reserve(brief))
        let answer = motion == .appeal ? Self.appeal : Self.clarification
        try #require(try await docket.finish(brief, answer: answer, publishAt: publishAt))
    }

    @Test func concurrentWakesPublishOneGroundedOrderAfterBothCitizenDecisions() async throws {
        try await withApp(configure: prepare) { app in
            try await sign(.appeal, at: hour, in: app)
            try await sign(.clarification, at: hour + 900, in: app)
            let docket = try await book(app)
            let worker = ReviewDecrees(docket: docket) { _ in Desk(recommendation: .issue(Self.conflict)) }
            async let first = worker()
            async let second = worker()
            let results = try await [first, second]
            #expect(results.compactMap { $0 } == [.published])
            #expect(try await worker() == nil)
            let entries = try await docket.reviews(for: 1)
            let entry = try #require(entries.first)
            #expect(entries.count == 1 && entry.revision == 2)
            #expect(entry.order.citations.map(\.text) == [Self.appeal.decision, Self.clarification.decision])
            #expect(try await PublishedDecreeRecord.find(1, on: app.db)?.content == Self.decree())
            #expect(try await CitizenFilingRecord.query(on: app.db).count() == 2)

            let client = try app.testing()
            let html = try await client.sendRequest(.GET, "/decrees/1").body.string
            let prior = try #require(html.range(of: #"id="clarification""#))
            let review = try #require(html.range(of: #"id="ex-officio-2""#))
            #expect(prior.lowerBound < review.lowerBound)
            let card = html[review.upperBound...]
            #expect(card.contains(Self.conflict.issue) && card.contains(Self.conflict.decision))
            #expect(card.contains(Self.conflict.reason) && card.contains("Reasons and passages cited"))
            #expect(card.contains(Self.appeal.decision) && card.contains(Self.clarification.decision))
            #expect(card.contains("/decrees/1#appeal") && card.contains("/decrees/1#clarification"))
            #expect(!html.contains("<form") && !html.contains("issue_order"))
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 3)
            #expect(try await AppointmentRecord.query(on: app.db).count() == 3)
        }
    }

    @Test func noGroundsIsInvisibleAndOnlyNewEvidenceCanReopenTheFile() async throws {
        try await withApp(configure: prepare) { app in
            let docket = try await book(app)
            let client = try app.testing()
            let brief = try #require(try await docket.next())
            try #require(try await docket.reserve(brief))
            let before = try await client.sendRequest(.GET, "/decrees/1").body.string
            #expect(try await docket.finish(brief, resolution: .noGrounds(reason: nil)))
            let after = try await client.sendRequest(.GET, "/decrees/1").body.string
            #expect(before == after)
            #expect(try await MinisterialReviewRecord.find(brief.ticket, on: app.db)?.resolution == .noGrounds(reason: nil))
            #expect(!after.contains(ReviewOrder.office) && !after.contains("ex-officio"))
            let later = FluentReviewDocket(database: app.db, now: { hour + 5400 })
            let slot = Sitting(at: hour + 6300)
            #expect(try await !later.schedule(for: slot))
            try await sign(.clarification, at: hour + 3600, in: app)
            #expect(try await later.schedule(for: slot))
            _ = try await FluentSessionAgenda(database: app.db, now: { slot.start }).callNext()
            let called = FluentReviewDocket(database: app.db, now: { slot.start })
            let worker = ReviewDecrees(docket: called) { _ in Desk(recommendation: .noGrounds(reason: nil)) }
            #expect(try await worker() == .noGrounds)
            #expect(try await later.reviews(for: 1).isEmpty)
            #expect(try await MinisterialReviewRecord.query(on: app.db).count() == 2)
        }
    }

    @Test func lateAnswerCannotSurviveANewClarificationOrAReplacementLease() async throws {
        try await withApp(configure: prepare) { app in
            let docket = try await book(app)
            let first = try #require(try await docket.next())
            #expect(try await docket.reserve(first))
            #expect(try await docket.next() == nil)
            let resumed = FluentReviewDocket(database: app.db, now: { hour + 3000 })
            let second = try #require(try await resumed.next())
            #expect(second.attempt == 2)
            #expect(try await resumed.reserve(second))
            #expect(try await !resumed.recordRejection(.invalidReason, for: first))
            let order = try first.resolve(Self.consequence)
            #expect(try await !resumed.finish(first, resolution: .issued(order)))
            try await sign(.clarification, at: hour + 3600, in: app)
            let later = FluentReviewDocket(database: app.db, now: { hour + 5400 })
            #expect(try await !later.finish(second, resolution: .issued(order)))
            #expect(try await MinisterialReviewRecord.find(second.ticket, on: app.db)?.resolution == .superseded)
            #expect(try await later.reviews(for: 1).isEmpty)
            #expect(try await later.schedule(for: Sitting(at: hour + 6300)))
        }
    }

    @Test func newEvidenceAfterACrashGetsItsOwnAttemptBudget() async throws {
        try await withApp(configure: prepare) { app in
            let docket = try await book(app)
            let first = try #require(try await docket.next())
            try #require(try await docket.reserve(first))
            try await sign(.clarification, at: hour + 3600, in: app)

            let later = FluentReviewDocket(database: app.db, now: { hour + 5400 })
            let changed = try #require(try await later.next())
            #expect(try await !later.reserve(changed))
            let old = try #require(try await MinisterialReviewRecord.find(first.ticket, on: app.db))
            #expect(old.resolution == .superseded && old.revision == 0 && old.attempts == 1)
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 2)

            let slot = Sitting(at: hour + 6300)
            try #require(try await later.schedule(for: slot))
            _ = try await FluentSessionAgenda(database: app.db, now: { slot.start }).callNext()
            let fresh = FluentReviewDocket(database: app.db, now: { slot.start })
            let brief = try #require(try await fresh.next())
            #expect(brief.ticket != first.ticket && brief.revision == 1 && brief.attempt == 1)
            #expect(try await fresh.reserve(brief))
            #expect(try await !later.finish(first, resolution: .noGrounds(reason: nil)))
        }
    }

    @Test func invalidEvidenceIsBoundedAndNeverBecomesAnOrder() async throws {
        try await withApp(configure: prepare) { app in
            _ = try await book(app)
            for index in 1...3 {
                let time = hour + 2700 + Double(index - 1) * 300
                let docket = FluentReviewDocket(database: app.db, now: { time })
                let brief = try #require(try await docket.next())
                #expect(brief.previousRejection == (index == 1 ? nil : .unknownPassage))
                let worker = ReviewDecrees(docket: docket) { attempt in
                    #expect(attempt == index)
                    return Desk(recommendation: .issue(Self.conflict)) // Neither citizen order exists.
                }
                #expect(try await worker() == (index < 3 ? .deferred : .unresolved))
            }
            let later = FluentReviewDocket(database: app.db, now: { hour + 3600 })
            #expect(try await later.next() == nil)
            #expect(try await later.reviews(for: 1).isEmpty)
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 3)
        }
    }
}

extension ReviewTests {
    @Test func releasedBudgetIsRequiredEvenForADecreeFromTheDailySchedule() async throws {
        try await withApp(configure: prepare) { app in
            let docket = try await book(app)
            let period = BudgetPeriod(Date(timeIntervalSince1970: hour + 2700))
            var budget = ResearchBudget()
            try budget.start(period)
            budget.modelCallsToday = budget.availableCalls(in: period)
            let ledger = ResearchBudgetRecord()
            ledger.id = period.month
            ledger.ledger = budget
            try await ledger.create(on: app.db)
            let worker = ReviewDecrees(docket: docket) { _ in Desk(recommendation: .issue(Self.consequence)) }
            #expect(try await worker() == nil)
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 0)
            let later = FluentReviewDocket(database: app.db, now: { hour + 3600 })
            let resumed = ReviewDecrees(docket: later) { attempt in
                #expect(attempt == 1)
                return Desk(recommendation: .issue(Self.consequence))
            }
            #expect(try await resumed() == .published)
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 1)
            let next = FluentReviewDocket(database: app.db, now: { hour + 5400 })
            #expect(try await !next.schedule(for: Sitting(at: hour + 6300)))
        }
    }

    @Test func lastCrashClosesPrivatelyWithoutAnotherCall() async throws {
        try await withApp(configure: prepare) { app in
            _ = try await book(app)
            for index in 0..<ReviewDecrees.maximumAttempts {
                let time = hour + 2700 + Double(index) * 300
                let resumed = FluentReviewDocket(database: app.db, now: { time })
                let brief = try #require(try await resumed.next())
                #expect(try await resumed.reserve(brief))
            }
            let later = FluentReviewDocket(database: app.db, now: { hour + 3600 })
            let resumed = ReviewDecrees(docket: later) { _ in
                Issue.record("Exhausted review should not request a model")
                return Desk(recommendation: .noGrounds(reason: nil))
            }
            #expect(try await resumed() == .unresolved)
            #expect(try await MinisterialReviewRecord.query(on: app.db).first()?.resolution == .failed)
            #expect(try await later.reviews(for: 1).isEmpty)
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 3)
        }
    }
}

extension ReviewTests {
    private struct UnavailableDesk: ReviewDesk {
        func examine(_ brief: ReviewBrief) async throws -> ReviewRecommendation {
            throw ConnectorError.transportFailure
        }
    }

    @Test func correctionSurvivesAnInterruptedRetryButNeverOutlivesTheReview() async throws {
        try await withApp(configure: prepare) { app in
            let docket = try await book(app)
            let first = ReviewDecrees(docket: docket) { _ in Desk(recommendation: .issue(Self.conflict)) }
            #expect(try await first() == .deferred)

            let retry = FluentReviewDocket(database: app.db, now: { hour + 3000 })
            let interrupted = ReviewDecrees(docket: retry) { _ in UnavailableDesk() }
            #expect(try await interrupted() == .deferred)
            let last = FluentReviewDocket(database: app.db, now: { hour + 3300 })
            let brief = try #require(try await last.next())
            #expect(brief.previousRejection == .unknownPassage && brief.attempt == 3)
            let worker = ReviewDecrees(docket: last) { _ in Desk(recommendation: .issue(Self.consequence)) }
            #expect(try await worker() == .published)
            let record = try #require(try await MinisterialReviewRecord.find(brief.ticket, on: app.db))
            #expect(record.rejection == nil && record.attempts == 3)
        }
    }

    @Test func newCitizenOrderRetiresRejectedBriefBeforeAnotherWake() async throws {
        try await withApp(configure: prepare) { app in
            let docket = try await book(app)
            let brief = try #require(try await docket.next())
            try #require(try await docket.reserve(brief))
            try await sign(.clarification, at: hour + 3600, in: app)
            let later = FluentReviewDocket(database: app.db, now: { hour + 5400 })
            #expect(try await !later.recordRejection(.invalidTool, for: brief))
            let record = try #require(try await MinisterialReviewRecord.find(brief.ticket, on: app.db))
            #expect(record.resolution == .superseded && record.rejection == nil)
            #expect(try await later.schedule(for: Sitting(at: hour + 6300)))
        }
    }

    @Test func rejectedReversalCanBeCorrectedAtTheNextWake() async throws {
        try await withApp(configure: prepare) { app in
            try await sign(.appeal, at: hour, in: app)
            try await sign(.clarification, at: hour + 900, in: app)
            let docket = try await book(app)
            let old = try #require(try await docket.next())
            let rejected = ReviewFinding(kind: .contradiction, evidence: ["decree", "appeal"],
                                         issue: Self.conflict.issue, decision: Self.conflict.decision,
                                         reason: Self.conflict.reason)
            let first = ReviewDecrees(docket: docket) { _ in Desk(recommendation: .issue(rejected)) }
            #expect(try await first() == .deferred)
            #expect(try await first() == nil)

            let resumed = FluentReviewDocket(database: app.db, now: { hour + 3000 })
            let brief = try #require(try await resumed.next())
            #expect(brief.previousRejection == .supersededRuling && brief.attempt == 2)
            let corrected = ReviewFinding(kind: .contradiction, evidence: ["decree", "clarification", "appeal"],
                                          issue: Self.conflict.issue, decision: Self.conflict.decision,
                                          reason: Self.conflict.reason)
            let second = ReviewDecrees(docket: resumed) { _ in Desk(recommendation: .issue(corrected)) }
            #expect(try await second() == .published)
            let record = try #require(try await MinisterialReviewRecord.find(old.ticket, on: app.db))
            #expect(record.rejection == nil && record.attempts == 2)
            let order = try #require(try await resumed.reviews(for: 1).first?.order)
            #expect(order.citations.map(\.id) == corrected.evidence)
            let html = try await app.testing().sendRequest(.GET, "/decrees/1").body.string
            let card = html[try #require(html.range(of: #"id="ex-officio-2""#)).upperBound...]
            for citation in order.citations { #expect(card.contains(citation.text)) }
            #expect(!html.contains("supersededRuling"))
        }
    }

    @Test func dismissalReasonIsBoundedPrivateAndCompatibleWithExistingRecords() async throws {
        let legacy = Data(#"{"noGrounds":{}}"#.utf8)
        #expect(try JSONDecoder().decode(ReviewResolution.self, from: legacy) == .noGrounds(reason: nil))
        try await withApp(configure: prepare) { app in
            let docket = try await book(app)
            let brief = try #require(try await docket.next())
            let client = try app.testing()
            let before = try await client.sendRequest(.GET, "/decrees/1").body.string
            let invalid = String(repeating: "x", count: ReviewRecommendation.dismissalLimit + 1)
            let initial = ReviewDecrees(docket: docket) { _ in Desk(recommendation: .noGrounds(reason: invalid)) }
            #expect(try await initial() == .deferred)
            let resumed = FluentReviewDocket(database: app.db, now: { hour + 3000 })
            #expect(try await resumed.next()?.previousRejection == .invalidDismissal)
            let note = "The refusal of shade is consistent with the original assessment."
            let retry = ReviewDecrees(docket: resumed) { _ in Desk(recommendation: .noGrounds(reason: note)) }
            #expect(try await retry() == .noGrounds)
            let row = try #require(try await MinisterialReviewRecord.find(brief.ticket, on: app.db))
            #expect(row.resolution == .noGrounds(reason: note))
            #expect(try await resumed.reviews(for: 1).isEmpty)
            // Calls change the Treasury statement, but leave the public proceedings untouched.
            let after = try await client.sendRequest(.GET, "/decrees/1").body.string
            #expect(!after.contains(note) && !after.contains(ReviewOrder.office))
            #expect(after.contains("Total recorded") && !before.contains("Total recorded"))
            #expect(after.components(separatedBy: #"id="proceedings""#).last ==
                    before.components(separatedBy: #"id="proceedings""#).last)
        }
    }
}

extension ReviewTests {
    @Test func reviewCompletedAfterTheBoundaryPublishesWithoutAnotherWake() async throws {
        // The provider and the synchronous database clock share a single locked timestamp.
        final class SlowDesk: ReviewDesk, @unchecked Sendable {
            private let lock = NSLock()
            private var time: TimeInterval
            init(start: TimeInterval) { time = start }
            func now() -> TimeInterval { lock.withLock { time } }
            func examine(_ brief: ReviewBrief) async throws -> ReviewRecommendation {
                lock.withLock { time += 30 }
                return .issue(ReviewTests.consequence)
            }
        }
        try await withApp(configure: prepare) { app in
            _ = try await book(app)
            let desk = SlowDesk(start: hour + 3590)
            let docket = FluentReviewDocket(database: app.db, now: desk.now)
            let worker = ReviewDecrees(docket: docket) { _ in desk }
            #expect(try await worker(pacedBy: desk.now) == .published)
            let order = try #require(try await docket.reviews(for: 1).first)
            #expect(order.recordedAt.timeIntervalSince1970 == hour + 3620)
            #expect(try await worker(pacedBy: desk.now) == nil)
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 1)
        }
    }

    @Test func missingOptionalComparisonAllowsAFreshPrimaryOnlyReview() async throws {
        try await withApp(configure: prepare) { app in
            let docket = try await bookWithComparison(app)
            let original = try #require(try await docket.next())
            try #require(original.related?.publicationID == 1)
            let entry = try #require(try await PublishedDecreeRecord.find(1, on: app.db))
            entry.content = nil
            try await entry.update(on: app.db)

            #expect(try await !docket.reserve(original))
            let fresh = try #require(try await docket.next())
            #expect(fresh.related == nil && fresh.attempt == 1)
            try #require(try await docket.reserve(fresh))
            let outcome = ReviewResolution.issued(try fresh.resolve(Self.consequence))
            #expect(try await !docket.recordRejection(.unknownPassage, for: original))
            #expect(try await !docket.finish(original, resolution: outcome))
            #expect(try await docket.finish(fresh, resolution: outcome))
            let row = try #require(try await MinisterialReviewRecord.find(original.ticket, on: app.db))
            #expect(row.relatedID == nil && row.relatedRevision == nil && row.closedAt != nil)
            #expect(try await docket.reviews(for: 2).count == 1)
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 1)
        }
    }

    @Test func losingAComparisonAfterSealingPreventsPublication() async throws {
        try await withApp(configure: prepare) { app in
            let docket = try await bookWithComparison(app)
            let brief = try #require(try await docket.next())
            try #require(try await docket.reserve(brief))
            let outcome = ReviewResolution.issued(try brief.resolve(Self.consequence))
            try #require(try await docket.finish(brief, resolution: outcome, publishAt: hour + 3600))

            let entry = try #require(try await PublishedDecreeRecord.find(1, on: app.db))
            entry.content = nil
            try await entry.update(on: app.db)
            try await FluentSessionAgenda(database: app.db, now: { hour + 5400 }).releaseOrders()
            #expect(try await MinisterialReviewRecord.find(brief.ticket, on: app.db)?.resolution == .superseded)
            #expect(try await docket.reviews(for: 2).isEmpty)
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 1)
        }
    }

    @Test func anAmendedComparisonIsReloadedBeforeSpendingAndLinksToTheAppeal() async throws {
        try await withApp(configure: prepare) { app in
            let docket = try await bookWithComparison(app)
            let original = try #require(try await docket.next())
            #expect(original.publicationID == 2 && original.related?.publicationID == 1)
            #expect(original.passages.contains { $0.id == "related" })
            try await sign(.appeal, at: hour + 3600, in: app)
            let later = FluentReviewDocket(database: app.db, now: { hour + 5400 })
            #expect(try await !later.reserve(original))
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 1)
            let fresh = try #require(try await later.next())
            #expect(fresh.attempt == 1 && fresh.revision == 0 && fresh.related?.revision == 1)
            #expect(!fresh.passages.contains { $0.id == "related" })
            let finding = ReviewFinding(kind: .consequence, evidence: ["decree", "related-appeal"],
                                        issue: "The tax register now follows a moving boundary.",
                                        decision: "Collectors shall register the shadow at noon.",
                                        reason: "Only one length can fit in the margin.")
            let worker = ReviewDecrees(docket: later) { _ in Desk(recommendation: .issue(finding)) }
            #expect(try await worker() == .published)
            let entry = try #require(try await later.reviews(for: 2).first)
            #expect(entry.order.citations.last?.text == Self.appeal.decision)
            let html = try await app.testing().sendRequest(.GET, "/decrees/2").body.string
            #expect(html.contains("/decrees/1#appeal") && !html.contains("/decrees/1#ruling"))
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 2)
        }
    }

    @Test(arguments: [false, true])
    func aChangedComparisonInvalidatesBothLiveAndSealedOrders(sealed: Bool) async throws {
        try await withApp(configure: prepare) { app in
            let docket = try await bookWithComparison(app)
            let brief = try #require(try await docket.next())
            try #require(try await docket.reserve(brief))
            // A comparison can influence an order even if the final text only cites the primary.
            let outcome = ReviewResolution.issued(try brief.resolve(Self.consequence))
            if sealed {
                try #require(try await docket.finish(brief, resolution: outcome, publishAt: hour + 3600))
            }
            // A late wake may have both orders to release in the same transaction.
            try await sign(.clarification, at: hour + 3600, in: app, publishAt: sealed ? hour + 5400 : nil)
            let later = FluentReviewDocket(database: app.db, now: { hour + 5400 })
            if sealed {
                try await FluentSessionAgenda(database: app.db, now: later.now).releaseOrders()
            } else {
                #expect(try await !later.finish(brief, resolution: outcome))
            }
            let row = try #require(try await MinisterialReviewRecord.find(brief.ticket, on: app.db))
            #expect(row.pending == nil && row.resolution == .superseded)
            #expect(try await later.reviews(for: 2).isEmpty)
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 2)
        }
    }

    @Test func legacySealedComparisonCanOnlyUseAnUnamendedDecree() async throws {
        try await withApp(configure: prepare) { app in
            let docket = try await bookWithComparison(app)
            let brief = try #require(try await docket.next())
            try #require(try await docket.reserve(brief))
            try #require(try await docket.finish(brief, resolution: .noGrounds(reason: nil), publishAt: hour + 3600))
            let legacy = try #require(try await MinisterialReviewRecord.find(brief.ticket, on: app.db))
            legacy.relatedRevision = nil
            try await legacy.update(on: app.db)
            #expect(try await legacy.evidenceIsCurrent(on: app.db))
            try await sign(.appeal, at: hour + 3600, in: app)
            try await FluentSessionAgenda(database: app.db, now: { hour + 5400 }).releaseOrders()
            #expect(try await MinisterialReviewRecord.find(brief.ticket, on: app.db)?.resolution == .superseded)
        }
    }

    @Test func aNewComparisonBetweenAttemptsRetainsTheDebitButDropsStaleGuidance() async throws {
        try await withApp(configure: prepare) { app in
            let docket = try await bookWithComparison(app)
            let brief = try #require(try await docket.next())
            try #require(try await docket.reserve(brief))
            try #require(try await docket.recordRejection(.unknownPassage, for: brief))
            try await sign(.clarification, at: hour + 3600, in: app)
            let later = FluentReviewDocket(database: app.db, now: { hour + 5400 })
            let retry = try #require(try await later.next())
            #expect(retry.attempt == 2 && retry.previousRejection == nil)
            #expect(retry.passages.contains { $0.id == "related-clarification" })
            try #require(try await later.reserve(retry))
            let row = try #require(try await MinisterialReviewRecord.find(brief.ticket, on: app.db))
            #expect(row.rejection == nil && row.relatedRevision == 1)
            #expect(try await later.finish(retry, resolution: .noGrounds(reason: nil)))
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 3)
        }
    }

    @Test func changedEvidencePreventsReleaseOfASealedReview() async throws {
        try await withApp(configure: prepare) { app in
            _ = try await book(app)
            let docket = FluentReviewDocket(database: app.db, now: { hour + 3000 })
            let worker = ReviewDecrees(docket: docket) { _ in Desk(recommendation: .issue(Self.consequence)) }
            #expect(try await worker(pacedBy: { hour + 3000 }) == .sealed)
            #expect(try await docket.reviews(for: 1).isEmpty)
            // The worker slept through publication. A new instruction is already on file.
            try await sign(.clarification, at: hour + 3600, in: app)
            let resumed = FluentSessionAgenda(database: app.db, now: { hour + 5400 })
            try await resumed.releaseOrders()
            let row = try #require(try await MinisterialReviewRecord.query(on: app.db).first())
            #expect(row.pending == nil && row.resolution == .superseded)
            #expect(try await docket.reviews(for: 1).isEmpty)
            let client = try app.testing()
            for path in ["/decrees", "/decrees/1", "/sittings/live"] {
                let response = try await client.sendRequest(.GET, path)
                #expect(response.status == .ok)
                let page = response.body.string
                #expect(!page.contains(Self.consequence.decision) && !page.contains("ex-officio-0"))
            }
        }
    }
}
