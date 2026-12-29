import Fluent
import Foundation
import Testing
import VaporTesting
@testable import UselessAffairs

struct SessionAgendaTests {
    private let hour = Double(20_000 * 86_400 + 3_600)

    private func prepare(_ app: Application) async throws {
        try await configure(app)
        try await app.autoMigrate()
        let decree = PublishedDecreeRecord()
        decree.reference = "MUA-DEC-1"
        decree.title = "A sufficiently important matter"
        try await decree.create(on: app.db)
    }

    @Test func fixedGridRecoversTimeWithoutMovingTheNextDeadline() throws {
        let policy = try ConsultationPolicy(schedule: .sessions)
        let slots = (0..<4).map { Sitting(at: hour + Double($0 * 900)) }
        #expect(slots.map(\.procedure) == [.ordinary, .appeal, .clarification, .exOfficio])
        #expect(try policy.deadline(at: hour + 300, first: true) == hour + 900)
        #expect(try policy.deadline(at: hour + 900, first: false) == hour + 1800)
        #expect(throws: EditorialError.staleEdition) {
            try policy.deadline(at: hour + 841, first: false)
        }
        #expect(Sitting(at: hour + 86400).id - slots[0].id == 96)
        #expect(!NationalReserve.eligible(slots[0].id, on: slots[0].id + 3))
        #expect(NationalReserve.eligible(slots[0].id, on: slots[0].id + 288))
        #expect(NationalReserve.eligible(19_997, on: slots[0].id))
        #expect(!NationalReserve.eligible(19_969, on: slots[0].id))
    }

    @Test func thirtyMixedRequestsShareTwoSeatsPerHourAndSurviveRestart() async throws {
        try await withApp(configure: prepare) { app in
            let agenda = FluentSessionAgenda(database: app.db, now: { hour })
            var bookings = [Appointment]()
            for index in 0..<30 {
                let ticket = UUID()
                let procedure: Procedure = index.isMultiple(of: 3) ? .clarification : .appeal
                let booking = try await agenda.book(ticket: ticket, publicationID: 1, procedure: procedure)
                #expect(booking.bookedFor == Sitting(at: hour).id + (index / 2) * 4 + 1 + index % 2)
                #expect(booking.calledIn == nil)
                bookings.append(booking)
            }
            let first = try #require(bookings.first)
            #expect(try await agenda.book(ticket: first.ticket, publicationID: 1, procedure: .clarification) == first)
            await #expect(throws: ConsultationError.invalidSlate) {
                try await agenda.book(ticket: first.ticket, publicationID: 1, procedure: .appeal)
            }
            await #expect(throws: ConsultationError.unavailable) {
                try await agenda.book(ticket: UUID(), publicationID: 12, procedure: .appeal)
            }
            #expect(try await agenda.callNext() == nil)
            let own = try await agenda.book(ticket: UUID(), publicationID: 1, procedure: .exOfficio)
            #expect(own.bookedFor == Sitting(at: hour).id + 3)

            // A long outage never converts an ordinary seat into a third citizen seat.
            for (offset, expected) in [(0, nil), (900, first), (1800, bookings[1]), (2700, own), (3600, nil)] {
                let time = hour + 7200 + Double(offset)
                let reopened = FluentSessionAgenda(database: app.db, now: { time })
                let called = try await reopened.callNext()
                #expect(called?.ticket == expected?.ticket)
                #expect(called?.bookedFor == expected?.bookedFor)
                if let called { #expect(called.calledIn == Sitting(at: time).id) }
                #expect(try await reopened.callNext() == called)
            }
            #expect(try await AppointmentRecord.query(on: app.db).filter(\.$calledIn == nil).count() == 28)
        }
    }

    @Test func newBookingsIncludeOutstandingAppointmentsAfterAnOutage() async throws {
        try await withApp(configure: prepare) { app in
            let before = FluentSessionAgenda(database: app.db, now: { hour })
            let first = try await before.book(ticket: UUID(), publicationID: 1, procedure: .appeal)
            let second = try await before.book(ticket: UUID(), publicationID: 1, procedure: .clarification)
            let resumed = FluentSessionAgenda(database: app.db, now: { hour + 3600 })
            let third = try await resumed.book(ticket: UUID(), publicationID: 1, procedure: .appeal)
            let fourth = try await resumed.book(ticket: UUID(), publicationID: 1, procedure: .clarification)
            #expect(third.bookedFor == Sitting(at: hour + 8100).id)
            #expect(fourth.bookedFor == Sitting(at: hour + 9000).id)
            for (offset, expected) in [(4500, first), (5400, second), (8100, third), (9000, fourth)] {
                let agenda = FluentSessionAgenda(database: app.db, now: { hour + Double(offset) })
                #expect(try await agenda.callNext()?.ticket == expected.ticket)
            }
        }
    }

    @Test func simultaneousFilingsAndConcurrentWakesCannotDoubleBook() async throws {
        try await withApp(configure: prepare) { app in
            let agenda = FluentSessionAgenda(database: app.db, now: { hour })
            async let a = agenda.book(ticket: UUID(), publicationID: 1, procedure: .appeal)
            async let b = agenda.book(ticket: UUID(), publicationID: 1, procedure: .clarification)
            let bookings = try await [a, b].sorted { $0.bookedFor < $1.bookedFor }
            #expect(bookings.map(\.bookedFor) == [Sitting(at: hour).id + 1, Sitting(at: hour).id + 2])
            let reopened = FluentSessionAgenda(database: app.db, now: { hour + 900 })
            async let first = reopened.callNext()
            async let second = reopened.callNext()
            let calls = try await [first, second]
            #expect(calls.map { $0?.ticket } == [bookings[0].ticket, bookings[0].ticket])
        }
    }

    @Test func quotasAccumulateButCannotBorrowFromLaterSittings() throws {
        let midnight = hour - 3600
        func period(_ seconds: Int) -> BudgetPeriod {
            BudgetPeriod(Date(timeIntervalSince1970: midnight + Double(seconds)))
        }
        var ledger = ResearchBudget()
        try ledger.start(period(0))
        let id = Sitting(at: midnight).id
        for _ in 0..<10 { _ = try ledger.apply(.editorialCall(day: id), in: period(0)) }
        #expect(throws: InvestigationError.modelBudgetExceeded) {
            try ledger.apply(.editorialCall(day: id), in: period(899))
        }
        #expect(ledger.availableCalls(in: period(900)) == 10)
        #expect(ledger.availableCalls(in: period(1800)) == 21)
        #expect(ledger.availableCalls(in: period(86399)) == 990)
        ledger.available = 30 * period(0).daysLeft
        #expect(ledger.availableSearches(in: period(0)) == 1)
        let search = BudgetOperation.investigate(id: Investigation.id(forConsultation: id), resource: .search)
        _ = try ledger.apply(search, in: period(0))
        #expect(throws: InvestigationError.searchBudgetExceeded) { try ledger.apply(search, in: period(3599)) }
        #expect(ledger.availableSearches(in: period(3600)) == 1)
        #expect(ledger.availableSearches(in: period(86399)) == 29)
        try ledger.start(period(86400))
        #expect(ledger.modelCallsToday == 0 && ledger.searchesToday == 0)
        #expect(ledger.availableCalls(in: period(86400)) == 10)
    }
}

extension SessionAgendaTests {
    @Test func delayIsPublicOnlyAfterTheWholeSittingHasElapsed() {
        let id = Sitting(at: hour).id
        let state = ConsultationCaseStatus.referred(lastActivity: .search, pause: .rateLimit)
        let onTime = CaseProgressViewModel(state, day: id, alternate: false, now: hour + 899)
        let late = CaseProgressViewModel(state, day: id, alternate: false, now: hour + 900)
        #expect(onTime.note?.contains("overrun") == false)
        #expect(late.note?.contains("overrun") == true)
        #expect(late.note?.contains("permitted frequency") == true)
        #expect(CaseProgressViewModel(.published(publicationID: 1), day: id, now: hour + 3600).note == nil)
        #expect(CaseProgressViewModel(state, day: 20_000, now: hour + 3600).note?.contains("overrun") == false)
    }
}

extension SessionAgendaTests {
    @Test func exceptionalDecisionsKeepTheirThirtyDayIntervalAcrossSittings() async throws {
        try await withApp(configure: prepare) { app in
            let marker = OpenDecisionDay()
            marker.id = 20_000
            try await marker.create(on: app.db)
            let store = FluentInvestigationStore(database: app.db)
            for offset in [-30, -29, 0, 1, 29, 30] {
                let id = Sitting.firstEdition(on: 20_000 + offset) + 86
                let seed = Investigation(id: Investigation.id(forConsultation: id), question: "Can a clock rest?",
                                         source: "Clock", observations: [], method: .question, webEnabled: true)
                let session = try await store.acquire(seed)
                #expect(try await store.mayAbstain(in: session) == (abs(offset) == 30))
                try await store.release(session)
            }
        }
    }
}

extension SessionAgendaTests {
    @Test func appointmentsSurviveUnfundedSittingsAndTheLastCallIsForJudgment() async throws {
        try await withApp(configure: prepare) { app in
            let midnight = hour - 3600
            let filing = FluentSessionAgenda(database: app.db, now: { midnight })
            let item = try await filing.book(ticket: UUID(), publicationID: 1, procedure: .appeal)
            let quarter = midnight + 900
            let period = BudgetPeriod(Date(timeIntervalSince1970: quarter))
            let ledger = ResearchBudgetRecord()
            ledger.id = period.month
            ledger.ledger = ResearchBudget(day: period.day, modelCallsToday: 19)
            try await ledger.create(on: app.db)
            let store = FluentInvestigationStore(database: app.db, now: { quarter })
            let investigation = Investigation(id: Investigation.id(forConsultation: item.bookedFor),
                                             question: "Do clocks deserve leave?", source: "Fixture",
                                             observations: [], method: .question, webEnabled: true)
            let session = try await store.acquire(investigation)
            #expect(try await store.reconcile(.init(limit: 1000, used: 0, keyLimit: nil, keyUsed: 0),
                                              in: session) == 0)
            try await store.updateUsage(from: .zero, to: .init(tokens: 100, microUSD: 0), in: session)
            let delayed = FluentSessionAgenda(database: app.db, now: { quarter })
            #expect(try await delayed.availableCalls() == 0)
            #expect(try await delayed.callNext() == nil)
            let next = FluentSessionAgenda(database: app.db, now: { quarter + 900 })
            let called = try #require(try await next.callNext())
            #expect(called.ticket == item.ticket)
            #expect(called.calledIn == item.bookedFor + 1)
        }
    }
}
