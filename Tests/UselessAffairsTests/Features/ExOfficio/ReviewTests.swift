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
        let finding: ReviewFinding?
        func examine(_ brief: ReviewBrief) async throws -> ReviewFinding? { finding }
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

    private func sign(_ motion: CitizenMotion, at time: Double, in app: Application) async throws {
        let intake = FluentCitizenRegister(database: app.db, now: { time })
        let appointment = try await intake.file(motion, publicationID: 1)
        let start = Sitting.start(of: appointment.bookedFor)
        let agenda = FluentSessionAgenda(database: app.db, now: { start })
        try #require(try await agenda.callNext()?.ticket == appointment.ticket)
        let docket = FluentCitizenRegister(database: app.db, now: { start })
        let brief = try #require(try await docket.next())
        try #require(try await docket.reserve(brief))
        try #require(try await docket.finish(brief, answer: motion == .appeal ? Self.appeal : Self.clarification))
    }

    @Test func concurrentWakesPublishOneGroundedOrderAfterBothCitizenDecisions() async throws {
        try await withApp(configure: prepare) { app in
            try await sign(.appeal, at: hour, in: app)
            try await sign(.clarification, at: hour + 900, in: app)
            let docket = try await book(app)
            let worker = ReviewDecrees(docket: docket) { _ in Desk(finding: Self.conflict) }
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
            #expect(try await docket.finish(brief, resolution: .noGrounds))
            let after = try await client.sendRequest(.GET, "/decrees/1").body.string
            #expect(before == after)
            #expect(try await MinisterialReviewRecord.find(brief.ticket, on: app.db)?.resolution == .noGrounds)
            #expect(!after.contains(ReviewOrder.office) && !after.contains("ex-officio"))
            let later = FluentReviewDocket(database: app.db, now: { hour + 5400 })
            let slot = Sitting(at: hour + 6300)
            #expect(try await !later.schedule(for: slot))
            try await sign(.clarification, at: hour + 3600, in: app)
            #expect(try await later.schedule(for: slot))
            _ = try await FluentSessionAgenda(database: app.db, now: { slot.start }).callNext()
            let called = FluentReviewDocket(database: app.db, now: { slot.start })
            let worker = ReviewDecrees(docket: called) { _ in Desk(finding: nil) }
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
            #expect(try await !later.finish(first, resolution: .noGrounds))
        }
    }

    @Test func invalidEvidenceIsBoundedAndNeverBecomesAnOrder() async throws {
        try await withApp(configure: prepare) { app in
            _ = try await book(app)
            for index in 1...3 {
                let time = hour + 2700 + Double(index - 1) * 300
                let docket = FluentReviewDocket(database: app.db, now: { time })
                let worker = ReviewDecrees(docket: docket) { attempt in
                    #expect(attempt == index)
                    return Desk(finding: Self.conflict) // Neither citizen order exists.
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
            let worker = ReviewDecrees(docket: docket) { _ in Desk(finding: Self.consequence) }
            #expect(try await worker() == nil)
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 0)
            let later = FluentReviewDocket(database: app.db, now: { hour + 3600 })
            let resumed = ReviewDecrees(docket: later) { attempt in
                #expect(attempt == 1)
                return Desk(finding: Self.consequence)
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
                return Desk(finding: nil)
            }
            #expect(try await resumed() == .unresolved)
            #expect(try await MinisterialReviewRecord.query(on: app.db).first()?.resolution == .failed)
            #expect(try await later.reviews(for: 1).isEmpty)
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 3)
        }
    }
}
