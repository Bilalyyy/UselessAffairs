import Fluent
import Foundation
import Testing
import VaporTesting
@testable import UselessAffairs

struct DailyCycleTests {
    // The HTTP views use the wall clock. Keep the simulated election in the past.
    private let day = 20_000
    private var start: TimeInterval { Double(day * 86_400 + 3_600) }

    // Write invalid JSON content without weakening the production decoder.
    private final class DamagedEdition: Model, @unchecked Sendable {
        static let schema = TopicRecord.schema
        @ID(custom: "day", generatedBy: .user) var id: Int?
        @Field(key: "edition") var payload: String
        init() {}
    }

    @Test func quarantinedEditionCannotBlockTheNextBallotOrEraseItsPrecedents() async throws {
        try await withApp(configure: prepare) { app in
            let policy = try ConsultationPolicy(schedule: .sessions)
            let id = Sitting(at: start).id
            let opening = cycle(app, at: start - 900, schedule: .sessions)
            _ = try await opening(policy: policy)
            let original = try #require(try await opening.ballots.latestPoll())
            try await DamagedEdition.query(on: app.db).filter(\.$id == id).set(\.$payload, to: "{}").update()

            let wake = cycle(app, at: start, schedule: .sessions)
            #expect(try await wake(policy: policy).ballot == .opened(id + 1))
            #expect(try await ConsultationSchedule.find(id, on: app.db)?.suspension == .invalidRecord)
            #expect(try await wake.editions.foundingSeats(before: id + 1) == TopicEdition.ballotSize)
            let history = try await wake.editions.recentHistory(before: id + 1)
            #expect(history.map(\.topic.question) == original.options.map(\.question))
            #expect(try await wake.editions.unseenStock(before: id + 1).entries.isEmpty)
            #expect(try await wake.editions.nationalReserve(before: id + 1).entries.isEmpty)

            for offset in [300, 900, 1200, 1500, 1800] {
                let time = start + Double(offset)
                _ = try await cycle(app, at: time, schedule: .sessions)(policy: policy)
                try await FluentTopicArchive(database: app.db, now: { time }).maintain()
            }
            #expect(try await PublishedDecreeRecord.query(on: app.db).first()?.content?.day == id + 1)
            #expect(try await DamagedEdition.find(id, on: app.db)?.payload == "{}")
        }
    }

    private struct Desk: EditorialDesk {
        var day = 20_000
        var qualifying = 8
        var ordinaryIDs: Set<Int>?

        func propose(count: Int) async throws -> [Topic] {
            (0..<count).map { index in
                let subject = "clock-\(day)-\(index)"
                return Topic(ballotQuestion: "Does \(subject) deserve an extra hour?")
            }
        }

        func review(_ topics: [Topic], precedents: [[EditorialPrecedent]]) async throws -> [TopicReview] {
            topics.indices.map { id in
                let status: EditorialVerdict = ordinaryIDs?.contains(id) == false ? .alternate : .eligible
                return .ranked(id, id < qualifying ? status : .unsafe, reason: "Make the lost hour more concrete.")
            }
        }
    }

    private struct Search: WebSearch {
        func quota(timeout: Duration) async throws -> SearchQuota {
            try SearchQuota(limit: 1000, used: 0, keyLimit: nil, keyUsed: 0)
        }

        func search(_ query: String, timeout: Duration) async throws -> SearchEvidence {
            let url = query == "clock drift" ? "https://example.org/drift" : "https://example.org/mechanism"
            return SearchEvidence(retrievedAt: Date(), sources: [.init(url: url, excerpt: "Clock mechanics")])
        }
    }

    private struct Planner: InvestigationPlanner {
        let maximumUsagePerCall = ModelUsage(tokens: 16_384, microUSD: 0)
        var failAfterSearch = false

        func nextAction(for plan: InvestigationPlan, budget: InvestigationBudget) async throws -> PlannerDecision {
            let usage = ModelUsage(tokens: 100, microUSD: 0)
            #expect(plan.isDebate)
            if plan.choices.contains(.prepareDebate) {
                if failAfterSearch { throw ConnectorError.transportFailure }
                return PlannerDecision(arguments: Debate(
                    thesis: "Timekeeping deserves compensation.", antithesis: "Rest would compromise punctuality."
                ), usage: usage)
            }
            #expect((plan.debate != nil) == (plan.choices == [.citeSources]))
            #expect(plan.facts["screeningSourceCount"] == 0)
            if plan.sources.isEmpty, plan.choices == [.citeSources] {
                #expect(budget.searchCredits == 0)
                return PlannerDecision(finding: WebFinding(
                    summary: "The extra hour is refused.", citations: [],
                    reason: "Time cannot be put on the payroll.", position: .antithesis,
                    reply: "The clock may rest between ticks."
                ), usage: usage)
            }
            if plan.sources.isEmpty {
                #expect(plan.choices == [.searchWeb])
                #expect(plan.queries.isEmpty)
                #expect(budget.remainingToolCalls == 25)
                return PlannerDecision(query: "clock drift", usage: usage)
            }
            #expect(plan.queries == ["clock drift"])
            return PlannerDecision(finding: WebFinding(
                summary: "No further hour is granted.", citations: [1],
                reason: "Punctuality prevails over compensation.", position: .antithesis,
                reply: "The clock may claim its overtime in seconds."
            ), usage: usage)
        }
    }

    private func prepare(_ app: Application) async throws {
        try await configure(app)
        try await app.autoMigrate()
    }

    private func cycle(
        _ app: Application, at time: TimeInterval, qualifying: Int = 8,
        failAfterSearch: Bool = false, failSelection: Bool = false, ordinaryIDs: Set<Int>? = nil,
        schedule: BallotSchedule = .duration, noticeTarget: NoticeTarget? = nil,
        diagnostics: InvestigationDiagnostics = .init()
    ) -> RunDailyCycle {
        let clock: @Sendable () -> TimeInterval = { time }
        let store = FluentTopicStore(database: app.db, now: clock, schedule: schedule)
        let polls = FluentConsultations(database: app.db, now: clock)
        let queue = FluentWinningCaseQueue(database: app.db, noticeTarget: noticeTarget, now: clock)
        let cases = FluentInvestigationStore(database: app.db, now: clock)
        let worker = RunDueInvestigation(queue: queue, diagnostics: diagnostics) { item in
            let planner = Planner(failAfterSearch: failAfterSearch)
            let limits = try item.limits(modelAllowance: OpenRouterPlanner.researchAllowance,
                                        perCall: planner.maximumUsagePerCall)
            return RunInvestigation(planner: planner, store: cases, limits: limits, webSearch: Search())
        }
        let select = SelectDailyTopics(store: store) {
            let day = try schedule.window(at: time).day
            if failSelection { throw ConnectorError.connectorUnavailable }
            let desk = Desk(day: day, qualifying: qualifying, ordinaryIDs: ordinaryIDs)
            return (desk, [])
        }
        return RunDailyCycle(ballots: polls, select: select, investigate: worker, now: clock,
                             agenda: FluentSessionAgenda(database: app.db, now: clock))
    }

    private struct RepeatingPlanner: InvestigationPlanner {
        static let firstQuery = "clock drift public buildings"
        let maximumUsagePerCall = ModelUsage(tokens: 16_384, microUSD: 0)

        func nextAction(for plan: InvestigationPlan, budget: InvestigationBudget) async throws -> PlannerDecision {
            let query = plan.queries.isEmpty ? Self.firstQuery : "public building clock drift"
            return PlannerDecision(query: query, usage: .zero)
        }
    }

    private struct FinalReader: InvestigationPlanner {
        let maximumUsagePerCall = ModelUsage(tokens: 16_384, microUSD: 0)
        var invalid = false

        func nextAction(for plan: InvestigationPlan, budget: InvestigationBudget) async throws -> PlannerDecision {
            if plan.choices == [.prepareDebate] {
                #expect(invalid)
                return PlannerDecision(arguments: Debate(
                    thesis: String(repeating: "T", count: 300), antithesis: "Clocks already take two breaks a day."
                ), usage: .zero)
            }
            #expect(plan.choices == [.citeSources])
            #expect(plan.debate != nil)
            #expect(plan.facts["remainingSearches"] == 0)
            #expect(budget.remainingToolCalls == 0)
            #expect(plan.queries == [RepeatingPlanner.firstQuery])
            return PlannerDecision(finding: .init(
                summary: String(repeating: "時", count: 640), citations: [1],
                reason: String(repeating: "é", count: invalid ? 1001 : 1000),
                position: .antithesis, reply: String(repeating: "R", count: 641)
            ), usage: .zero)
        }
    }

    @Test func duplicateClosesResearchEvenWhenTheFallbackDraftIsRejected() async throws {
        try await withApp(configure: prepare) { app in
            let policy = try ConsultationPolicy(duration: "60")
            _ = try await cycle(app, at: start)(policy: policy)
            let close = start + 60
            let queue = FluentWinningCaseQueue(database: app.db, now: { close })
            let log = FluentInvestigationDiagnostics(database: app.db)
            let first = RunDueInvestigation(queue: queue, diagnostics: .init(record: log.record)) { item in
                let planner = RepeatingPlanner()
                return try RunInvestigation(
                    planner: planner, store: FluentInvestigationStore(database: app.db, now: { close }),
                    limits: item.limits(modelAllowance: OpenRouterPlanner.researchAllowance, perCall: planner.maximumUsagePerCall),
                    webSearch: Search(), fallbackPlanners: [FinalReader(invalid: true)]
                )
            }
            await #expect(throws: InvestigationError.invalidPlan) { try await first() }
            let incidents = try await InvestigationIncidentRecord.query(on: app.db).sort(\.$id).all()
            #expect(incidents.map(\.cause) == ["repeatedQuery", "reasonTooLong"])
            #expect(incidents.map(\.switchingModel) == [true, false])
            #expect(try await PublishedDecreeRecord.query(on: app.db).count() == 0)
            try await InvestigationIncidentRecord.query(on: app.db).delete()

            let saved = try #require(try await InvestigationRecord.query(on: app.db).first()?.progress.preparedDebate)
            let retry = FluentWinningCaseQueue(database: app.db, now: { close + 300 })
            let finish = RunDueInvestigation(queue: retry) { item in
                #expect(item.finalReviewOnly)
                let planner = FinalReader()
                return try RunInvestigation(
                    planner: planner, store: FluentInvestigationStore(database: app.db, now: { close + 300 }),
                    limits: item.limits(modelAllowance: OpenRouterPlanner.researchAllowance, perCall: planner.maximumUsagePerCall)
                )
            }
            let report = try #require(try await finish())
            #expect(report.previousStepCount == 4)
            #expect(report.progress.preparedDebate == saved)
            #expect(report.progress.actions.suffix(2) == [.prepareDebate, .citeSources])
            let ledger = try #require(try await ResearchBudgetRecord.query(on: app.db).first())
            #expect(ledger.ledger.searchesToday == 1)
            let decree = try #require(try await PublishedDecreeRecord.query(on: app.db).first())
            let page = try await app.testing().sendRequest(.GET, "/decrees/\(try decree.requireID())")
            #expect(page.status == .ok)
            #expect(page.body.string.contains(String(repeating: "時", count: 640)))
            #expect(page.body.string.contains(String(repeating: "é", count: 1000)))
            #expect(page.body.string.contains(String(repeating: "R", count: 641)))
            #expect(page.body.string.contains(String(repeating: "T", count: 300)))
        }
    }

    private struct FollowUpPlanner: InvestigationPlanner {
        let maximumUsagePerCall = ModelUsage(tokens: 16_384, microUSD: 0)

        func nextAction(for plan: InvestigationPlan, budget: InvestigationBudget) async throws -> PlannerDecision {
            switch plan.queries.count {
            case 0:
                #expect(plan.choices == [.searchWeb])
                return PlannerDecision(query: "municipal clock mechanism", usage: maximumUsagePerCall)
            case 1:
                #expect(plan.choices == [.prepareDebate, .searchWeb])
                return PlannerDecision(query: "public timekeeping standards", usage: maximumUsagePerCall)
            default:
                if plan.choices == [.prepareDebate] {
                    #expect(budget.remainingSteps == 2 && budget.remainingToolCalls == 0)
                    return PlannerDecision(arguments: Debate(
                        thesis: "A clock on continuous duty earns an extra hour.",
                        antithesis: "Continuous duty is the function of a clock and earns no overtime."
                    ), usage: maximumUsagePerCall)
                }
                #expect(plan.choices == [.citeSources])
                #expect(!plan.allowsAbstention)
                #expect(plan.facts["remainingSearches"] == 0)
                #expect(budget.remainingToolCalls == 0 && budget.remainingSteps == 1)
                #expect(plan.sources.count == 1)
                return PlannerDecision(finding: .init(
                    summary: "The extra hour is refused.", citations: [1],
                    reason: "The clock measures the shift but performs no overtime.", position: .antithesis,
                    reply: "The hands may instead take turns resting at noon."
                ), usage: maximumUsagePerCall)
            }
        }
    }

    @Test(arguments: [false, true])
    func aFollowUpWithoutNewSourcesGoesStraightToDecree(acrossWakes: Bool) async throws {
        try await withApp(configure: prepare) { app in
            _ = try await cycle(app, at: start)(policy: .init(duration: "60"))
            let before = try #require(try await ResearchBudgetRecord.query(on: app.db).first()?.ledger)
            let close = start + 60
            let log = FluentInvestigationDiagnostics(database: app.db)
            func wake(_ time: TimeInterval, finalReview: Bool = false) -> RunDueInvestigation {
                let queue = FluentWinningCaseQueue(database: app.db, now: { time })
                return RunDueInvestigation(queue: queue, diagnostics: .init(record: log.record)) { item in
                    #expect(item.finalReviewOnly == finalReview)
                    let planner = FollowUpPlanner()
                    return try RunInvestigation(
                        planner: planner, store: FluentInvestigationStore(database: app.db, now: { time }),
                        limits: item.limits(modelAllowance: OpenRouterPlanner.researchAllowance, perCall: planner.maximumUsagePerCall),
                        webSearch: item.finalReviewOnly ? nil : Search()
                    )
                }
            }
            // Both independent searches return the same URL. On a later wake
            // the decision must be possible without even a Tavily connector.
            var now = close
            if acrossWakes {
                for _ in 0..<2 {
                    _ = try await wake(now)(oneStep: true)
                    now += ConsultationSchedule.retryDelay
                }
            }
            let report = try #require(try await wake(now, finalReview: acrossWakes)())
            #expect(report.progress.queries.count == 2)
            #expect(report.progress.isComplete)
            let ledger = try #require(try await ResearchBudgetRecord.query(on: app.db).first()?.ledger)
            #expect(ledger.searchesToday - before.searchesToday == 2)
            #expect(ledger.modelCallsToday - before.modelCallsToday == 4)
            #expect(try await InvestigationIncidentRecord.query(on: app.db).count() == 0)
            let decree = try #require(try await PublishedDecreeRecord.query(on: app.db).first()?.content)
            #expect(decree.sources == ["https://example.org/mechanism"])
            #expect(decree.position == .antithesis)
        }
    }

    @Test func voteDeterminesDecreeAndNextBallotWaitsForTheDeadline() async throws {
        try await withApp(configure: prepare) { app in
            let policy = try ConsultationPolicy()
            let opening = try await cycle(app, at: start)(policy: policy)
            #expect(opening.ballot == .opened(day))
            #expect(opening.investigation == nil)
            let polls = FluentConsultations(database: app.db, now: { start + 300 })
            let poll = try #require(try await polls.latestPoll())
            #expect(poll.options.count == 3)
            #expect(poll.closes == start + 86_400)
            let choice = poll.options[2]
            #expect(try await polls.vote(day: day, candidate: choice.id, marker: "citizen") == .accepted)

            let early = try await cycle(app, at: poll.closes - 1)(policy: policy)
            #expect(early.ballot == .waiting(day))
            #expect(try await TopicRecord.query(on: app.db).count() == 2)
            #expect(try await ConsultationRecord.query(on: app.db).count() == 1)
            #expect(try await InvestigationRecord.query(on: app.db).count() == 0)

            // The frozen slate still opens when fresh generation is unavailable.
            let deadline = try await cycle(app, at: poll.closes, failSelection: true)(policy: policy)
            #expect(deadline.ballot == .opened(day + 1))
            #expect(deadline.investigation?.investigation.question == choice.question)
            let decree = try #require(try await PublishedDecreeRecord.query(on: app.db).first())
            #expect(decree.title == choice.question)
            #expect(decree.content?.position == .antithesis)
            #expect(decree.content?.debate?.thesis == "Timekeeping deserves compensation.")
            #expect(decree.content?.debate?.antithesis == "Rest would compromise punctuality.")
            #expect(decree.content?.sources == ["https://example.org/drift"])
            let replay = try await cycle(app, at: poll.closes + 1, failSelection: true)(policy: policy)
            #expect(replay.ballot == .existing(day + 1))
            #expect(replay.investigation == nil)
            #expect(try await PublishedDecreeRecord.query(on: app.db).count() == 1)
            #expect(try await ConsultationSchedule.query(on: app.db).count() == 1)
            let ledger = try #require(try await ResearchBudgetRecord.query(on: app.db).first())
            #expect(ledger.ledger.searchesToday == 1)
            #expect(ledger.ledger.modelCallsToday == 3)

            // The second edition owes only the opening fee for its stock ballot.
            let treasury = FluentTreasury(database: app.db)
            let journal = try await treasury.journal(for: "consultation-\(day)")
            #expect(journal.reservations.map(\.number) == Array(1...6))
            let spending = CaseExpenditure(journal)
            #expect(spending.selection == 2_000)
            #expect(spending.investigation == 5_500)
            #expect(spending.consultation == 510)
            #expect(spending.publication == 250)
            #expect(spending.total == 8_260)
            #expect(journal.charges.map(\.service) == [.opening, .counting, .publication])
            #expect(journal.reservations.filter { $0.resource == .search }.count == 1)
            #expect(journal.reservations.filter { $0.resource == .deliberation }.count == 5)
            let next = try await treasury.journal(for: "consultation-\(day + 1)")
            #expect(CaseExpenditure(next).total == 500)
            let publicationID = try decree.requireID()
            let register = try await app.testing().sendRequest(.GET, "/decrees")
            #expect(register.body.string.contains("class=\"register-card\" href=\"/decrees/\(publicationID)\""))
            #expect(register.body.string.contains("Opposition upheld · M$ 8,260"))
            #expect(!register.body.string.contains("Statement of reasons"))
            try await app.testing().test(.GET, "/decrees/\(publicationID)", afterResponse: { response async in
                let html = response.body.string
                #expect(response.status == .ok)
                #expect(html.contains("Preliminary assessment · M$ 2,000"))
                #expect(html.contains("Investigation · M$ 5,500"))
                #expect(html.contains("Total recorded · M$ 8,260"))
                #expect(!html.contains("consultation-\(day)"))
            })
            // The Ministry page must follow the issued decree, not tomorrow's open ballot.
            let directory = try await app.testing().sendRequest(.GET, "/")
            let html = directory.body.string
            #expect(directory.status == .ok)
            let report = try await app.testing().sendRequest(.GET, "/consultations/\(day)")
            #expect(report.body.string.contains("Decree published"))
            #expect(report.body.string.contains(#"aria-current="step">Decree</li>"#))
            #expect(!report.body.string.contains("case-minute"))
            #expect(report.body.string.contains("href=\"/decrees/\(publicationID)\""))
            #expect(!report.body.string.contains("Examination adjourned pending the next sitting"))
            #expect(html.contains("href=\"/decrees/\(publicationID)\""))
            #expect(html.contains("href=\"/consultations/\(day)\""))
            #expect(html.contains(choice.question))
            #expect(html.contains("Total expenditure</dt><dd>M$ 8,260</dd>"))
            #expect(html.contains("Sources cited</dt><dd>1"))
            #expect(html.contains("Ballots accepted</dt><dd>1"))
            #expect(html.contains("Ministerial deliberations</dt><dd>M$ 5,000</dd>"))
            #expect(html.contains("Research expenditure</dt><dd>M$ 2,500</dd>"))
            #expect(html.contains("Includes M$ 510 in electoral expenses and M$ 250 in publication costs."))
            #expect(!html.contains("Deliberations reserved"))
            #expect(!html.contains("Searches reserved"))
            #expect(!html.contains("M$ 2,000"))
            #expect(!html.contains("clock drift"))
            #expect(!html.contains("name=\"token\""))
        }
    }

    @Test func appealedWinnerStartsResearchOnlyAfterClosure() async throws {
        try await withApp(configure: prepare) { app in
            let policy = try ConsultationPolicy(duration: "60")
            let wake = cycle(app, at: start, ordinaryIDs: [3, 4])
            _ = try await wake(policy: policy)
            let polls = FluentConsultations(database: app.db, now: { start + 1 })
            let poll = try #require(try await polls.latestPoll())
            #expect(poll.options.map(\.id) == [3, 4, 0])
            #expect(poll.options.last?.admission == .appeal)
            #expect(try await polls.vote(day: day, candidate: 0, marker: "citizen") == .accepted)
            let edition = try await wake.editions.load(day: day)
            #expect(edition.searchesUsed == 0)
            #expect(edition.attempts == 2)
            let counted = try #require(try await polls.latestPoll())
            let item = try WinningCase(poll: counted, edition: edition, now: poll.closes)
            #expect(item.initial.actions == [.assessQuestion])
            #expect(item.initial.sources.isEmpty)
            #expect(item.initial.priorQueries.isEmpty)
            let completed = try await cycle(app, at: poll.closes)(policy: policy)
            #expect(completed.investigation?.progress.queries == ["clock drift"])
            let decree = try #require(try await PublishedDecreeRecord.query(on: app.db).first())
            #expect(decree.content?.sources == ["https://example.org/drift"])
            let report = try await app.testing().sendRequest(.GET, "/consultations")
            #expect(report.body.string.contains("Admitted on appeal"))
            #expect(report.body.string.contains("Appeals upheld</dt><dd>1"))
            #expect(report.body.string.contains("Final candidacies</dt><dd>3"))
            #expect(!report.body.string.contains("mechanism clock"))
        }
    }

    @Test func recalledRunnerUpStartsResearchOnlyOnElection() async throws {
        try await withApp(configure: prepare) { app in
            let policy = try ConsultationPolicy(duration: "60")
            let polls = FluentConsultations(database: app.db, now: { start + 1 })
            _ = try await cycle(app, at: start, qualifying: 3)(policy: policy)
            let original = try #require(try await polls.latestPoll())
            for (i, id) in [0, 2, 0].enumerated() {
                _ = try await polls.vote(day: day, candidate: id, marker: "citizen-\(i)")
            }
            _ = try await cycle(app, at: original.closes)(policy: policy)
            let recallDay = day + 3
            let later = start + 3 * 86_400
            let desk = cycle(app, at: later, ordinaryIDs: [3, 4])
            let reserve = try await desk.editions.nationalReserve(before: recallDay)
            #expect(reserve.entries.map(\.id) == [2, 1])
            #expect(reserve.available(on: day + 2).isEmpty)
            #expect(reserve.available(on: recallDay).map(\.id) == [2, 1])
            #expect(reserve.available(on: day + 31).isEmpty)
            _ = try await desk(policy: policy)
            let second = try #require(try await polls.latestPoll())
            let recalled = try #require(second.options.last)
            #expect(second.options.count == 3)
            #expect(recalled.admission == .recall(day: day, candidate: 2))
            #expect(recalled.question == original.options[2].question)
            let reopened = cycle(app, at: later + 1, failSelection: true)
            #expect(try await reopened(policy: policy).ballot == .existing(recallDay))
            let secondPolls = FluentConsultations(database: app.db, now: { later + 1 })
            _ = try await secondPolls.vote(day: recallDay, candidate: recalled.id, marker: "citizen")
            let result = try await cycle(app, at: second.closes)(policy: policy)
            let progress = try #require(result.investigation?.progress)
            #expect(progress.queries == ["clock drift"])
            #expect(progress.sources.map(\.url) == ["https://example.org/drift"])
            let journal = try await FluentTreasury(database: app.db).journal(for: "consultation-\(recallDay)")
            #expect(journal.reservations.count { $0.resource == .search } == 1)
            let next = FluentTopicStore(database: app.db, now: { later + 86_400 })
            let remaining = try await next.nationalReserve(before: recallDay + 1)
            #expect(!remaining.entries.contains { $0.topic.question == recalled.question })
            let report = try await app.testing().sendRequest(.GET, "/consultations")
            #expect(report.body.string.contains("Recalled from the National Reserve"))
            #expect(report.body.string.contains("Recalls from the National Reserve</dt><dd>1"))
        }
    }

    @Test func skippedBallotDoesNotConsumeTheLastCandidacy() async throws {
        try await withApp(configure: prepare) { app in
            let policy = try ConsultationPolicy(duration: "60")
            _ = try await cycle(app, at: start, qualifying: 3)(policy: policy)
            _ = try await cycle(app, at: start + 60)(policy: policy)
            let skipped = cycle(app, at: start + 3 * 86_400, qualifying: 0)
            #expect(try await skipped(policy: policy).ballot == .incomplete(day + 3, count: 2))
            let provisional = try await skipped.editions.load(day: day + 3)
            #expect(provisional.admissions?.count == 2)
            let next = cycle(app, at: start + 4 * 86_400, qualifying: 1)
            #expect(try await next(policy: policy).ballot == .opened(day + 4))
            let frozen = try await next.editions.load(day: day + 4)
            #expect(Array(frozen.slate.suffix(2)) == provisional.slate)
        }
    }

    @Test func reserveFillsVacanciesBeforeAnotherBatchIsCommissioned() async throws {
        try await withApp(configure: prepare) { app in
            let policy = try ConsultationPolicy(duration: "60")
            _ = try await cycle(app, at: start, qualifying: 3)(policy: policy)
            _ = try await cycle(app, at: start + 60)(policy: policy)
            let later = start + 7 * 86_400
            let wake = cycle(app, at: later, qualifying: 1)
            let result = try await wake(policy: policy)
            #expect(result.ballot == .opened(day + 7))
            let frozen = try await wake.editions.load(day: day + 7)
            #expect(frozen.slate.count == 3)
            // The rejected proposals are gone. The two recalls keep their original IDs.
            #expect(frozen.topics.count == 3)
            #expect(frozen.shortlist == [0, TopicEdition.batchSize, TopicEdition.batchSize + 1])
            let poll = try #require(try await wake.ballots.latestPoll())
            _ = try WinningCase(poll: poll, edition: frozen, now: poll.closes)
            #expect(frozen.attempts == 2)
            #expect(frozen.searchesUsed == 0)
            #expect(frozen.remainingInvestigationCredits == 25)
            #expect(frozen.admissions?.count == 2)
            #expect(frozen.shortlist?.first == 0)
            let history = try await wake.editions.recentHistory(before: day + 8)
            #expect(history.filter { $0.day == day + 7 }.map(\.topic) == frozen.slate)
        }
    }

    @Test(arguments: [CommunicationMode.draft, .publish])
    func onlyTheSelectedDecreeReachesBuffer(mode: CommunicationMode) async throws {
        try await withApp(configure: prepare) { app in
            let policy = try ConsultationPolicy(firstDuration: "60")
            let page = RecordingPage()
            let target = NoticeTarget(channel: page.channelID, mode: mode)
            _ = try await cycle(app, at: start, noticeTarget: target)(policy: policy)
            #expect(try await CommunicationRecord.query(on: app.db).count() == 0)
            _ = try await cycle(app, at: start + 60, noticeTarget: target)(policy: policy)
            let ledger = try #require(try await ResearchBudgetRecord.query(on: app.db).first()?.ledger)
            let time = start + 7 * 3600
            var office = await page.office(app, at: time)
            office.mode = mode
            office.verifyRecord = { _, event in #expect(event == .decree(publicationID: 1)) }
            // Creating a decree alone never permits dispatch.
            _ = try await office()
            #expect(await page.reads == 0)
            let editor = RecordingEditor()
            office.gazette = SelectGazette(schedule: .daily, store: FluentGazetteStore(database: app.db, now: { time })) {
                editor
            }
            let report = try await office()
            #expect(report.submitted == (mode == .publish ? 1 : 0))
            #expect(report.drafted == (mode == .draft ? 1 : 0))
            _ = try await office()
            #expect(await editor.readings.count == 1)
            let notices = await page.drafts + page.submissions
            try #require(notices.count == 1)
            #expect(notices[0].contains("OFFICIAL GAZETTE · MUA-DEC-\(day)"))
            #expect(notices[0].contains("No further hour is granted."))
            #expect(notices[0].hasSuffix("/decrees/1"))
            #expect(!notices[0].contains("clock drift") && !notices[0].contains("M$"))
            let after = try #require(try await ResearchBudgetRecord.query(on: app.db).first()?.ledger)
            #expect(after.modelCallsToday == ledger.modelCallsToday + 1)
            #expect(after.searchesToday == ledger.searchesToday)
        }
    }

    @Test func concurrentWakesAndNoVotesKeepOneRecommendationAndOneDecree() async throws {
        try await withApp(configure: prepare) { app in
            let policy = try ConsultationPolicy(firstDuration: "60")
            let wake = cycle(app, at: start)
            async let first = wake(policy: policy)
            async let second = wake(policy: policy)
            _ = try await (first, second)
            #expect(try await ConsultationRecord.query(on: app.db).count() == 1)
            let poll = try #require(try await FluentConsultations(database: app.db).latestPoll())
            #expect(poll.closes == start + 60)
            let late = try await cycle(app, at: start + 900)(policy: policy)
            #expect(late.investigation?.investigation.question == poll.options.first?.question)
            #expect(try await PublishedDecreeRecord.query(on: app.db).count() == 1)
            #expect(try await ResearchBudgetRecord.query(on: app.db).first()?.ledger.searchesToday == 1)
        }
    }

    @Test(arguments: [0, 1, 2, 3])
    func directOrEmptySelectionNeverNeedsAnotherWake(qualifying: Int) async throws {
        try await withApp(configure: prepare) { app in
            let policy = try ConsultationPolicy(enabled: qualifying == 3 ? "false" : "true")
            let wake = cycle(app, at: start, qualifying: qualifying)
            let result = try await wake(policy: policy)
            let expected: RunDailyCycle.Ballot = switch qualifying {
            case 0: .noCandidates(day)
            case 3: .opened(day)
            default: .incomplete(day, count: qualifying)
            }
            #expect(result.ballot == expected)
            #expect((result.investigation != nil) == (qualifying == 3))
            #expect(try await ConsultationRecord.query(on: app.db).count() == (qualifying == 3 ? 1 : 0))
            let before = try await ResearchBudgetRecord.query(on: app.db).first()?.ledger.modelCallsToday
            _ = try await wake(policy: policy)
            #expect(try await ResearchBudgetRecord.query(on: app.db).first()?.ledger.modelCallsToday == before)
            #expect(try await PublishedDecreeRecord.query(on: app.db).count() == (qualifying == 3 ? 1 : 0))
            #expect(try await CommunicationRecord.query(on: app.db).count() == 0)
            #expect(try await ConsultationSchedule.query(on: app.db).count() == 0)
        }
    }

    @Test func closureRemovesMarkersBeforeProviderFailureWithoutANewBallot() async throws {
        try await withApp(configure: prepare) { app in
            let policy = try ConsultationPolicy(firstDuration: "60")
            _ = try await cycle(app, at: start)(policy: policy)
            let polls = FluentConsultations(database: app.db, now: { start + 1 })
            let ballot = try #require(try await polls.latestPoll())
            let candidate = ballot.options[0].id
            for index in 0..<6 {
                #expect(try await polls.vote(day: day, candidate: candidate, marker: "v\(index)") == .accepted)
            }
            _ = try await cycle(app, at: ballot.closes - 0.01)(policy: policy)
            #expect(try await ParticipationRecord.query(on: app.db).count() == 6)
            let interrupted = try await cycle(app, at: ballot.closes, failAfterSearch: true)(policy: policy)
            #expect(interrupted.investigation == nil)
            let pending = try #require(try await ConsultationSchedule.find(day, on: app.db))
            #expect(pending.suspension == nil && pending.nextAttempt == ballot.closes + 300)
            #expect(try await ParticipationRecord.query(on: app.db).count() == 0)
            _ = try await cycle(app, at: ballot.closes + 1)(policy: policy)
            let closed = try #require(try await polls.latestPoll())
            #expect(closed.day == day)
            let report = try #require(closed.report(at: ballot.closes))
            #expect(report.accepted == 6)
            #expect(report.unusual == 6)
            #expect(report.winner.id == candidate)
            #expect(try await ParticipationRecord.query(on: app.db).count() == 0)
        }
    }

    @Test func failedPlannerResumesAfterBackoffWithoutRepeatingTheSearch() async throws {
        try await withApp(configure: prepare) { app in
            let policy = try ConsultationPolicy(enabled: "false")
            let interrupted = try await cycle(app, at: start, failAfterSearch: true)(policy: policy)
            #expect(interrupted.investigation == nil)
            let pending = try #require(try await ConsultationSchedule.find(day, on: app.db))
            #expect(pending.suspension == nil && pending.nextAttempt == start + 300)
            let early = try await cycle(app, at: start + 299)(policy: policy)
            #expect(early.investigation == nil)
            let retry = try await cycle(app, at: start + 300)(policy: policy)
            #expect(retry.investigation?.previousStepCount == 3)
            let journal = try await FluentTreasury(database: app.db).journal(for: "consultation-\(day)")
            #expect(CaseExpenditure(journal).investigation == 6_500)
            #expect(journal.reservations.filter { $0.resource == .search }.count == 1)
            #expect(try await PublishedDecreeRecord.query(on: app.db).count() == 1)
            #expect(try await ResearchBudgetRecord.query(on: app.db).first()?.ledger.searchesToday == 1)
        }
    }

    @Test func interruptedSelectionResumesBeforeOpeningWithoutRebuyingEvidence() async throws {
        try await withApp(configure: prepare) { app in
            let store = FluentTopicStore(database: app.db, now: { start })
            let select = SelectDailyTopics(store: store, desk: Desk())
            _ = try await select(day: day, oneStep: true)
            let partial = try await store.load(day: day)
            #expect(partial.next == .review)
            let wake = try await cycle(app, at: start + 60)(policy: .init())
            #expect(wake.ballot == .opened(day))
            let ledger = try #require(try await ResearchBudgetRecord.query(on: app.db).first())
            #expect(ledger.ledger.searchesToday == 0)
            #expect(ledger.ledger.modelCallsToday == 2)
        }
    }

    @Test func midnightBetweenSelectionAndOpeningCannotCreateAStaleBallot() async throws {
        try await withApp(configure: prepare) { app in
            let current = cycle(app, at: start)
            let midnight = Double(day + 1) * 86_400
            let polls = FluentConsultations(database: app.db, now: { midnight })
            // The UTC date changes between selection and the opening transaction.
            let wake = RunDailyCycle(ballots: polls, select: current.select,
                                     investigate: current.investigate, now: { start })
            _ = try await wake(policy: .init())
            #expect(try await ConsultationRecord.query(on: app.db).count() == 0)
            #expect(try await ConsultationSchedule.query(on: app.db).count() == 0)
            let next = try await cycle(app, at: midnight)(policy: .init())
            #expect(next.ballot == .opened(day + 1))
        }
    }

    @Test func overdueWinnerGetsTheLastTwoCallsBeforeNewSelection() async throws {
        try await withApp(configure: prepare) { app in
            let policy = try ConsultationPolicy()
            _ = try await cycle(app, at: start)(policy: policy)
            let late = start + 86_400
            let ledger = try #require(try await ResearchBudgetRecord.query(on: app.db).first())
            try ledger.ledger.start(BudgetPeriod(Date(timeIntervalSince1970: late)))
            ledger.ledger.modelCallsToday = ResearchBudget.dailyModelCalls - 2
            try await ledger.update(on: app.db)

            let next = try await cycle(app, at: late, failSelection: true)(policy: policy)
            #expect(next.ballot == .opened(day + 1))
            let stored = try #require(try await TopicRecord.find(day + 1, on: app.db))
            #expect(stored.edition.isStockBallot && stored.edition.attempts == 0)
            let publication = try #require(try await PublishedDecreeRecord.query(on: app.db).first())
            #expect(publication.content?.day == day)
            #expect(publication.content?.outcome == .ruling)
            #expect(publication.content?.sources.isEmpty == true)
            let remaining = try #require(try await ResearchBudgetRecord.query(on: app.db).first()?.ledger)
            #expect(remaining.modelCallsToday == ResearchBudget.dailyModelCalls)
            #expect(remaining.searchesToday == 0)
            #expect(try await TopicRecord.query(on: app.db).count() == 2)
            #expect(try await ConsultationSchedule.query(on: app.db).count() == 1)
        }
    }

    @Test func failedSelectionDoesNotBlockThePreviousWinner() async throws {
        try await withApp(configure: prepare) { app in
            let policy = try ConsultationPolicy()
            _ = try await cycle(app, at: start, qualifying: 3)(policy: policy)
            await #expect(throws: ConnectorError.connectorUnavailable) {
                try await cycle(app, at: start + 86_400, failSelection: true)(policy: policy)
            }
            #expect(try await PublishedDecreeRecord.query(on: app.db).count() == 1)
            #expect(try await ConsultationSchedule.query(on: app.db).count() == 0)
        }
    }

    @Test func multiDayVoteSkipsUnusableEditionsAndDoesNotBackfill() async throws {
        try await withApp(configure: prepare) { app in
            let policy = try ConsultationPolicy(duration: "172800")
            _ = try await cycle(app, at: start)(policy: policy)
            let middle = try await cycle(app, at: start + 86_400, failSelection: true)(policy: policy)
            #expect(middle.ballot == .waiting(day))
            let late = try await cycle(app, at: start + 4 * 86_400)(policy: policy)
            #expect(late.ballot == .opened(day + 4))
            #expect(late.investigation?.investigation.id == "consultation-\(day)")
            #expect(try await TopicRecord.query(on: app.db).count() == 2)
        }
    }
}

extension DailyCycleTests {
    private struct Refiner: RefinementDesk {
        var failDraft = false
        var reject = false
        var question = "May an hour lost by a clock be claimed as overtime?"
        var onDraft: @Sendable () async throws -> Void = {}

        func rewrite(_ brief: ReserveRefinement) async throws -> Topic {
            if failDraft { throw ConnectorError.transportFailure }
            #expect(brief.feedback == "Make the lost hour more concrete.")
            try await onDraft()
            return Topic(ballotQuestion: question)
        }

        func compare(_ first: Topic, _ second: Topic, precedents: [String]) async throws -> BlindReview {
            #expect(!precedents.contains(first.question) && !precedents.contains(second.question))
            let better: BlindReview.Preference = first.question.contains("overtime") ? .first : .second
            return BlindReview(preferred: reject ? .neither : better, reason: "Reviewed")
        }
    }

    private func refinements(_ wake: RunDailyCycle, in app: Application, desk: Refiner = Refiner()) -> RefineReserve {
        let store = FluentRefinementStore(database: app.db, now: wake.now)
        return RefineReserve(editions: wake.editions, store: store) { desk }
    }

    @Test(arguments: [false, true])
    func sealedInquiryLeavesTimeForAnEditorialStepWithoutDelayingPublication(slowDraft: Bool) async throws {
        final class Clock: @unchecked Sendable {
            private let lock = NSLock()
            private var elapsed = 0.0
            func advance() { lock.withLock { elapsed += 110 } }
            func read() -> Double { lock.withLock { elapsed } }
        }
        try await withApp(configure: prepare) { app in
            let policy = try ConsultationPolicy(schedule: .sessions)
            let slot = Sitting(at: start)
            func sitting(_ offset: Double, slow: Bool = false, compareOnly: Bool = false) async throws -> RunDailyCycle.Result {
                let clock = Clock()
                let time = start + offset
                var wake = cycle(app, at: time, ordinaryIDs: [0, 1, 2, 3, 4], schedule: .sessions)
                wake.now = { time + clock.read() }
                let desk = Refiner(failDraft: compareOnly, onDraft: { if slow { clock.advance() } })
                wake.refine = refinements(wake, in: app, desk: desk)
                return try await wake(policy: policy)
            }
            _ = try await sitting(-900)
            #expect(try await sitting(0).refinement == nil)
            let reading = try await sitting(300)
            #expect(reading.investigation?.progress.isComplete == false)
            #expect(reading.refinement == nil)
            // A second wake has no fresh report, but the investigation is still open.
            #expect(try await sitting(320).refinement == nil)
            let decision = try await sitting(620, slow: slowDraft)
            #expect(decision.investigation?.progress.isComplete == true)
            #expect(decision.refinement == (slowDraft ? .drafted : .adopted))
            #expect(try await ConsultationSchedule.find(slot.id, on: app.db)?.nextAttempt == slot.next.start)
            #expect(try await PublishedDecreeRecord.query(on: app.db).count() == 0)
            let treasury = FluentTreasury(database: app.db)
            let reference = "refinement-\(day)"
            #expect(try await treasury.journal(for: reference).reservations.count == (slowDraft ? 1 : 2))
            _ = try await sitting(900)
            #expect(try await PublishedDecreeRecord.query(on: app.db).count() == 1)
            _ = try await sitting(1200, compareOnly: true)
            _ = try await sitting(1500, compareOnly: true)
            #expect(try await RefinementRecord.find(day, on: app.db)?.stage == .adopted)
            #expect(try await treasury.journal(for: reference).reservations.count == 2)
        }
    }

    @Test func sessionRefinementProtectsTwoReleasedCallsEvenAfterSealing() async throws {
        try await withApp(configure: prepare) { app in
            let policy = try ConsultationPolicy(schedule: .sessions)
            for offset in [-900, 0, 300, 600] {
                _ = try await cycle(app, at: start + Double(offset), schedule: .sessions)(policy: policy)
            }
            let time = start + 620
            let period = BudgetPeriod(Date(timeIntervalSince1970: time))
            let ledger = try #require(try await ResearchBudgetRecord.find(period.month, on: app.db))
            let store = FluentRefinementStore(database: app.db, now: { time })
            let ballot = period.sitting.next.id
            guard case .start = try await store.availability(on: ballot) else {
                Issue.record("The sealed case should leave room for a revision")
                return
            }
            // Another reservation between the initial read and the first debit.
            ledger.ledger.modelCallsToday += ledger.ledger.availableCalls(in: period) - 3
            try await ledger.update(on: app.db)
            let editions = FluentTopicStore(database: app.db, now: { time }, schedule: .sessions)
            let reserve = try await editions.nationalReserve(before: ballot + 1)
            let job = try #require(reserve.entries.first.flatMap(ReserveRefinement.init))
            #expect(try await store.advance(job, on: ballot, to: .drafting) == false)
            #expect(try await RefinementRecord.find(day, on: app.db) == nil)
            #expect(try await ResearchBudgetRecord.find(period.month, on: app.db)?.ledger.availableCalls(in: period) == 3)
        }
    }

    @Test func idleWakeRepairsAnUnseenAlternateBeforeRewritingAnyRunnerUp() async throws {
        try await withApp(configure: prepare) { app in
            let policy = try ConsultationPolicy(duration: "3600")
            let time = start + 120
            _ = try await cycle(app, at: start, qualifying: 6, ordinaryIDs: [0, 1, 2, 3, 4])(policy: policy)
            var wake = cycle(app, at: time)
            wake.refine = refinements(wake, in: app)
            #expect(try await wake(policy: policy).refinement == .adopted)
            #expect(try await wake(policy: policy).refinement == nil)
            let record = try #require(try await RefinementRecord.find(day, on: app.db))
            #expect(record.origin == day && record.candidate == 5)
            let draft = try #require(record.job.draft)
            let next = cycle(app, at: start + 86_400, failSelection: true)
            #expect(try await next(policy: policy).ballot == .opened(day + 1))
            let ballot = try await next.editions.load(day: day + 1)
            #expect(ballot.slate.last == draft && ballot.isStockBallot)
            let original = try await next.editions.load(day: day)
            #expect(original.topic(for: 5) == record.job.original)
            #expect(!original.slate.contains(draft))
        }
    }

    private func refinementWake(_ app: Application, desk: Refiner) async throws -> RunDailyCycle {
        let policy = try ConsultationPolicy(firstDuration: "60")
        _ = try await cycle(app, at: start, qualifying: 3)(policy: policy)
        let time = start + 86_400
        var wake = cycle(app, at: time, qualifying: 3)
        wake.refine = refinements(wake, in: app, desk: desk)
        let primary = try await wake(policy: policy)
        #expect(primary.investigation != nil)
        #expect(primary.ballot == .opened(day + 1))
        #expect(try await RefinementRecord.query(on: app.db).count() == 0)
        return wake
    }

    @Test func idleWakesRefineOnceWithoutChangingTheFirstBallotOrRebuyingEvidence() async throws {
        try await withApp(configure: prepare) { app in
            let wake = try await refinementWake(app, desk: Refiner())
            let policy = try ConsultationPolicy()
            async let first = wake(policy: policy)
            async let second = wake(policy: policy)
            let results = try await [first, second]
            #expect(results.compactMap(\.refinement) == [.adopted])
            #expect(!results.contains { $0.refinementFailed })
            let record = try #require(try await RefinementRecord.find(day + 1, on: app.db))
            let revised = try #require(record.job.draft)
            let edition = try await wake.editions.load(day: day)
            #expect(edition.topic(for: record.candidate) == record.job.original)
            let reserve = try await wake.editions.nationalReserve(before: day + 2)
            #expect(reserve.entries.first?.topic == revised)
            #expect(reserve.entries.first?.ballotPlace == 1)
            #expect(reserve.available(on: day + 2).isEmpty)
            #expect(try await wake(policy: policy).refinement == nil)
            let treasury = FluentTreasury(database: app.db)
            let journal = try await treasury.journal(for: "refinement-\(day + 1)")
            #expect(journal.reservations.map(\.phase) == [.refinement, .refinement])
            #expect(CaseExpenditure(journal).refinement == 2_000)
            #expect(CaseExpenditure(journal).searches.units == 0)
            let date = Date(timeIntervalSince1970: start + 86_400)
            let monthly = try await treasury.expenditure(in: BudgetPeriod(date))
            #expect(monthly.refinement == ServiceTotal(units: 2, amount: 2_000))
            let third = cycle(app, at: start + 3 * 86_400, ordinaryIDs: [3, 4])
            _ = try await third(policy: policy)
            let frozen = try await third.editions.load(day: day + 3)
            let id = try #require(frozen.shortlist?.first { frozen.topic(for: $0) == revised })
            #expect(frozen.admissions?[id]?.route == .recall(day: day, candidate: record.candidate))
            guard case .unsearched = frozen.screening(for: id) else {
                Issue.record("Unexpected research before the election")
                return
            }
        }
    }

    private func saveDraft(in wake: RunDailyCycle, on workDay: Int) async throws -> ReserveRefinement {
        let store = try #require(wake.refine?.store)
        let reserve = try await wake.editions.nationalReserve(before: workDay + 1)
        var job = try #require(reserve.entries.first.flatMap(ReserveRefinement.init))
        #expect(try await store.advance(job, on: workDay, to: .drafting))
        job.draft = try await Refiner().rewrite(job)
        #expect(try await store.advance(job, on: workDay, to: .drafted))
        return job
    }

    @Test func aRecallBetweenSittingsRetiresTheDraftWithoutPayingForComparison() async throws {
        try await withApp(configure: prepare) { app in
            let old = start - Double(NationalReserve.coolingDays * 86_400)
            let oldPolicy = try ConsultationPolicy(duration: "60")
            _ = try await cycle(app, at: old, qualifying: 3)(policy: oldPolicy)
            _ = try await cycle(app, at: old + 60, qualifying: 3)(policy: oldPolicy)
            let policy = try ConsultationPolicy(schedule: .sessions)
            let slot = Sitting(at: start)
            _ = try await cycle(app, at: start, qualifying: 3, schedule: .sessions)(policy: policy)
            var drafting = cycle(app, at: start + 610, schedule: .sessions)
            drafting.refine = refinements(drafting, in: app)
            let job = try await saveDraft(in: drafting, on: slot.next.id)

            let next = cycle(app, at: start + 900, qualifying: 1, schedule: .sessions)
            _ = try await next(policy: policy)
            let poll = try #require(try await next.ballots.latestPoll())
            try #require(poll.options.contains { $0.admission == job.reference })
            _ = try await cycle(app, at: start + 1200, schedule: .sessions)(policy: policy)
            var late = cycle(app, at: start + 1500, schedule: .sessions)
            late.refine = refinements(late, in: app)
            #expect(try await !late(policy: policy).refinementFailed)
            #expect(try await RefinementRecord.find(day, on: app.db)?.stage == .retained)
            let journal = try await FluentTreasury(database: app.db).journal(for: "refinement-\(day)")
            #expect(journal.reservations.count == 1)
        }
    }

    @Test func indexFailureResumesFromTheSavedDraftWithoutPayingForAnotherRewrite() async throws {
        try await withApp(configure: prepare) { app in
            let index = CreateTopicIndex()
            let desk = Refiner(onDraft: { try await index.revert(on: app.db) })
            let wake = try await refinementWake(app, desk: desk)
            let workDay = day + 1
            let interrupted = try await wake(policy: .init())
            #expect(interrupted.refinementFailed)
            let row = try #require(try await RefinementRecord.find(workDay, on: app.db))
            #expect(row.stage == .drafted)
            #expect(row.job.draft?.question == desk.question)
            let treasury = FluentTreasury(database: app.db)
            #expect(try await treasury.journal(for: "refinement-\(workDay)").reservations.count == 1)

            try await index.prepare(on: app.db)
            let resumed = refinements(wake, in: app, desk: Refiner(failDraft: true))
            #expect(try await resumed(day: workDay) == .adopted)
            #expect(try await treasury.journal(for: "refinement-\(workDay)").reservations.count == 2)
        }
    }

    @Test func draftMatchingAnotherBallotIsRetiredBeforeComparison() async throws {
        try await withApp(configure: prepare) { app in
            let wake = try await refinementWake(app, desk: Refiner())
            let workDay = day + 1
            let current = try await wake.editions.load(day: workDay)
            let copy = try #require(current.slate.first)
            let refine = refinements(wake, in: app, desk: Refiner(question: copy.question))
            #expect(try await refine(day: workDay) == .retained)
            let treasury = FluentTreasury(database: app.db)
            #expect(try await treasury.journal(for: "refinement-\(workDay)").reservations.count == 1)
        }
    }

    @Test func savedDraftResumesAtComparisonAndRejectionPreservesTheOriginal() async throws {
        try await withApp(configure: prepare) { app in
            let wake = try await refinementWake(app, desk: Refiner(failDraft: true, reject: true))
            let job = try await saveDraft(in: wake, on: day + 1)
            let resumed = try await wake(policy: .init())
            #expect(resumed.refinement == .retained)
            let after = try await wake.editions.nationalReserve(before: day + 2)
            #expect(after.entries.first?.topic == job.original)
            #expect(try await FluentTreasury(database: app.db).journal(for: "refinement-\(day + 1)").reservations.count == 2)
        }
    }

    @Test func obsoleteBriefRemainsOnFileWithoutBuyingAComparison() async throws {
        try await withApp(configure: prepare) { app in
            let wake = try await refinementWake(app, desk: Refiner())
            let workDay = day + 1
            let job = try await saveDraft(in: wake, on: workDay)
            var archived = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(job)) as? [String: Any])
            archived.removeValue(forKey: "feedback")
            let row = try #require(try await RefinementRecord.find(workDay, on: app.db))
            row.job = try JSONDecoder().decode(ReserveRefinement.self, from: JSONSerialization.data(withJSONObject: archived))
            try await row.update(on: app.db)
            #expect(try await wake(policy: .init()).refinement == nil)
            #expect(try await RefinementRecord.find(workDay, on: app.db)?.stage == .drafted)
            let journal = try await FluentTreasury(database: app.db).journal(for: "refinement-\(workDay)")
            #expect(journal.reservations.count == 1)
        }
    }

    @Test func savedDraftDoesNotStartComparisonAfterSharedQuotaRunsOut() async throws {
        try await withApp(configure: prepare) { app in
            let wake = try await refinementWake(app, desk: Refiner())
            let store = try #require(wake.refine?.store)
            let workDay = day + 1
            let job = try await saveDraft(in: wake, on: workDay)
            let ledger = try #require(try await ResearchBudgetRecord.query(on: app.db).first())
            ledger.ledger.modelCallsToday = ResearchBudget.dailyModelCalls
            try await ledger.update(on: app.db)
            guard case .unavailable = try await store.availability(on: workDay) else {
                Issue.record("No allowance remains for a comparison")
                return
            }
            #expect(try await store.advance(job, on: workDay, to: .comparing) == false)
            #expect(try await FluentTreasury(database: app.db).journal(for: "refinement-\(workDay)").reservations.count == 1)
        }
    }

    @Test func lateComparisonCannotChangeTheNextDaysReserve() async throws {
        try await withApp(configure: prepare) { app in
            let wake = try await refinementWake(app, desk: Refiner())
            let store = try #require(wake.refine?.store)
            let workDay = day + 1
            var job = try await saveDraft(in: wake, on: workDay)
            let draft = try #require(job.draft)
            #expect(try await store.advance(job, on: workDay, to: .comparing))
            job.record(try await Refiner().compare(job.original, draft, precedents: []), draftFirst: false)
            let late = FluentRefinementStore(database: app.db, now: { Double(workDay + 1) * 86_400 })
            #expect(try await late.advance(job, on: workDay, to: .adopted) == false)
            let after = try await wake.editions.nationalReserve(before: workDay + 1)
            #expect(after.entries.first?.topic == job.original)
        }
    }

    @Test func failedOptionalWorkDoesNotReissueAnUncertainCall() async throws {
        try await withApp(configure: prepare) { app in
            let wake = try await refinementWake(app, desk: Refiner(failDraft: true))
            #expect(try await wake(policy: .init()).refinementFailed)
            #expect(try await wake(policy: .init()).refinement == nil)
            #expect(try await FluentTreasury(database: app.db).journal(for: "refinement-\(day + 1)").reservations.count == 1)
        }
    }
}

extension DailyCycleTests {
    @Test func parisDeadlineSurvivesMidnightAndReplacesTheLegacyWindowWithoutOverlap() async throws {
        try await withApp(configure: prepare) { app in
            let date = try Date("2026-12-28T00:00:00Z", strategy: .iso8601).timeIntervalSince1970
            let first = Int(date / 86_400)
            let old = try ConsultationPolicy(firstDuration: "43200")
            _ = try await cycle(app, at: date)(policy: old)
            _ = try await cycle(app, at: date + 43_200)(policy: old)

            let policy = try ConsultationPolicy(schedule: .paris)
            let opening = date + 14 * 3600 + 0.625
            let midnight = date + 86_400
            let cutoff = midnight + 8 * 3600
            let result = try await cycle(app, at: opening, schedule: .paris)(policy: policy)
            #expect(result.ballot == .opened(first + 1))
            let ballot = try #require(try await ConsultationRecord.find(first + 1, on: app.db)?.poll)
            #expect(ballot.closes == cutoff)
            #expect(try await ConsultationSchedule.find(first + 1, on: app.db)?.nextAttempt == cutoff)
            #expect(try await ConsultationRecord.find(first, on: app.db)?.poll.closes == date + 43_200)
            let before = try await ResearchBudgetRecord.query(on: app.db).first()?.ledger
            #expect(before?.day == 28)
            let idle = try await cycle(app, at: midnight, failSelection: true, schedule: .paris)(policy: policy)
            #expect(idle.ballot == .existing(first + 1))
            #expect(try await ResearchBudgetRecord.query(on: app.db).first()?.ledger.modelCallsToday == before?.modelCallsToday)
            #expect(try await TopicRecord.query(on: app.db).count() == 2)

            let finalVote = FluentConsultations(database: app.db, now: { cutoff - 0.01 })
            #expect(try await finalVote.vote(day: first + 1, candidate: ballot.options[1].id, marker: "last") == .accepted)
            let atDeadline = FluentConsultations(database: app.db, now: { cutoff })
            await #expect(throws: ConsultationError.closed) {
                try await atDeadline.vote(day: first + 1, candidate: ballot.options[2].id, marker: "late")
            }
            let next = try await cycle(app, at: cutoff + 300, schedule: .paris)(policy: policy)
            #expect(next.investigation?.investigation.question == ballot.options[1].question)
            #expect(next.ballot == .opened(first + 2))
            #expect(try await atDeadline.latestPoll()?.closes == cutoff + 86_400)
            #expect(try await PublishedDecreeRecord.query(on: app.db).count() == 2)
        }
    }

    @Test func parisDeadlineTracksBothClockChangesAndRejectsStaleReservations() async throws {
        for (instant, hours) in [("2027-03-27T08:00:00Z", 23), ("2027-10-30T07:00:00Z", 25)] {
            let start = try Date(instant, strategy: .iso8601).timeIntervalSince1970
            let schedule = BallotSchedule.paris
            let old = try schedule.window(at: start - 0.125)
            #expect(old.end == start)
            let next = try schedule.window(at: start)
            #expect(next.day == old.day + 1)
            #expect(next.end == start + Double(hours * 3600))
            #expect(try schedule.window(at: start + 0.125).end == next.end)
        }
        try await withApp(configure: prepare) { app in
            let cutoff = try Date("2026-12-29T08:00:00Z", strategy: .iso8601).timeIntervalSince1970
            let store = FluentTopicStore(database: app.db, now: { cutoff }, schedule: .paris)
            let expired = TopicEdition(day: Int(cutoff / 86_400))
            await #expect(throws: EditorialError.staleEdition) {
                try await store.reserve(expired)
            }
            let ballots = FluentConsultations(database: app.db, now: { cutoff })
            await #expect(throws: EditorialError.staleEdition) {
                try await ballots.openToday(day: expired.day, policy: .init(schedule: .paris))
            }
            #expect(try await ResearchBudgetRecord.query(on: app.db).count() == 0)
        }
    }
}

extension DailyCycleTests {
    @Test func quarterlyWakesPreserveVotesAndSkipMissedEmptyWindows() async throws {
        try await withApp(configure: prepare) { app in
            let policy = try ConsultationPolicy(schedule: .sessions)
            let id = Sitting(at: start).next.id
            let first = try await cycle(app, at: start + 300, schedule: .sessions)(policy: policy)
            #expect(first.ballot == .opened(id))
            let polls = FluentConsultations(database: app.db, now: { start + 500 })
            let poll = try #require(try await polls.latestPoll())
            #expect(poll.closes == start + 900)
            #expect(try await polls.vote(day: id, candidate: poll.options[1].id, marker: "local") == .accepted)
            let late = start + 7200 + 300
            let wake = cycle(app, at: late, schedule: .sessions)
            let result = try await wake(policy: policy)
            #expect(result.investigation?.investigation.question == poll.options[1].question)
            #expect(result.ballot == .opened(id + 8))
            #expect(try await polls.latestPoll()?.closes == start + 8100)
            #expect(try await ParticipationRecord.query(on: app.db).count() == 0)
            #expect(try await wake(policy: policy).ballot == .existing(id + 8))
            #expect(try await ConsultationRecord.query(on: app.db).count() == 2)
            #expect(try await PublishedDecreeRecord.query(on: app.db).count() == 1)
            let agenda = FluentSessionAgenda(database: app.db, now: { late })
            let ticket = try await agenda.book(ticket: UUID(), publicationID: 1, procedure: .appeal)
            #expect(ticket.bookedFor == id + 9)
            let reserved = try await cycle(app, at: start + 8100, schedule: .sessions)(policy: policy)
            #expect(reserved.ballot == .reserved(id + 9))
            #expect(try await TopicRecord.find(ticket.bookedFor, on: app.db) == nil)
            let called = try await cycle(app, at: start + 9000, schedule: .sessions)(policy: policy)
            #expect(called.appointment?.ticket == ticket.ticket)
            #expect(called.ballot == .opened(id + 10))
        }
    }

    @Test func zeroReleasedCallsStillAllowAStockBallot() async throws {
        try await withApp(configure: prepare) { app in
            let policy = try ConsultationPolicy(schedule: .sessions)
            let midnight = start - 3600
            _ = try await cycle(app, at: midnight - 900, schedule: .sessions)(policy: policy)
            let period = BudgetPeriod(Date(timeIntervalSince1970: midnight))
            let ledger = try #require(try await ResearchBudgetRecord.find(period.month, on: app.db))
            ledger.ledger = ResearchBudget(day: period.day, modelCallsToday: ResearchBudget.dailyModelCalls)
            try await ledger.update(on: app.db)
            let wake = cycle(app, at: midnight, failSelection: true, schedule: .sessions)
            let result = try await wake(policy: policy)
            let next = Sitting(at: midnight).next.id
            #expect(result.ballot == .opened(next))
            #expect(try await wake.editions.load(day: next).isStockBallot)
            #expect(try await ResearchBudgetRecord.find(period.month, on: app.db)?.ledger.modelCallsToday
                    == ResearchBudget.dailyModelCalls)
        }
    }

    @Test func deferralDoesNotSpendOrReplayMissedSelections() async throws {
        try await withApp(configure: prepare) { app in
            let policy = try ConsultationPolicy(schedule: .sessions)
            let midnight = start - 3600
            let id = Sitting(at: midnight).next.id
            let ledger = ResearchBudgetRecord()
            let period = BudgetPeriod(Date(timeIntervalSince1970: midnight))
            ledger.id = period.month
            ledger.ledger = ResearchBudget(day: period.day, modelCallsToday: 9)
            try await ledger.create(on: app.db)
            let early = try await cycle(app, at: midnight, failSelection: true, schedule: .sessions)(policy: policy)
            #expect(early.ballot == .deferred(id))
            let short = try await cycle(app, at: midnight + 1770, failSelection: true, schedule: .sessions)(policy: policy)
            #expect(short.ballot == .deferred(id + 1))
            #expect(try await TopicRecord.query(on: app.db).count() == 0)
            let later = try await cycle(app, at: midnight + 1800, schedule: .sessions)(policy: policy)
            #expect(later.ballot == .opened(id + 2))
            #expect(try await ResearchBudgetRecord.find(period.month, on: app.db)?.ledger.modelCallsToday == 11)
        }
    }
}

extension DailyCycleTests {
    @Test func aFullUTCDayOfSittingsUsesTheSharedLedgerAcrossIndependentWakes() async throws {
        try await withApp(configure: prepare) { app in
            let midnight = try Date("2027-04-01T00:00:00Z", strategy: .iso8601).timeIntervalSince1970
            let policy = try ConsultationPolicy(schedule: .sessions)
            let first = Sitting(at: midnight).id
            _ = try await cycle(app, at: midnight - 900, schedule: .sessions)(policy: policy)
            for quarter in 0..<96 {
                let time = midnight + Double(quarter * 900)
                let result = try await cycle(app, at: time, schedule: .sessions)(policy: policy)
                #expect(result.ballot == .opened(first + quarter + 1))
                #expect(result.investigation == nil)
                #expect(try await PublishedDecreeRecord.query(on: app.db).count() == quarter)
                let reading = try await cycle(app, at: time + 300, schedule: .sessions)(policy: policy)
                #expect(reading.investigation?.investigation.id == Investigation.id(forConsultation: first + quarter))
                _ = try await cycle(app, at: time + 600, schedule: .sessions)(policy: policy)
                #expect(try await ConsultationSchedule.find(first + quarter, on: app.db)?.ready == true)
            }
            let boundary = FluentWinningCaseQueue(database: app.db, now: { midnight + 86_400 })
            _ = try await boundary.prepareNext()
            let budget = try #require(try await ResearchBudgetRecord.find(202704, on: app.db)?.ledger)
            // Eight admissible proposals per draw cover eight ballots in three draws.
            let draws = 96 * TopicEdition.ballotSize / TopicEdition.batchSize
            #expect(budget.modelCallsToday == draws * 2 + 96 * 2 + 30)
            #expect(budget.searchesToday == 30)
            #expect(try await PublishedDecreeRecord.query(on: app.db).count() == 96)
            #expect(try await ConsultationSchedule.query(on: app.db).count() == 1)
        }
    }
}

extension DailyCycleTests {
    @Test func sessionsRespectAnExistingDailyPollAndItsWinningCase() async throws {
        try await withApp(configure: prepare) { app in
            _ = try await cycle(app, at: start)(policy: .init(duration: "3600"))
            let policy = try ConsultationPolicy(schedule: .sessions)
            let early = try await cycle(app, at: start + 1200, failSelection: true, schedule: .sessions)(policy: policy)
            #expect(early.ballot == .waiting(day))
            let polls = FluentConsultations(database: app.db, now: { start + 2550 })
            let previous = try #require(try await polls.latestPoll())
            #expect(previous.closes == start + 3600)
            #expect(try await polls.vote(day: day, candidate: previous.options[2].id, marker: "vote") == .accepted)
            let time = start + 3600
            let next = try await cycle(app, at: time, schedule: .sessions)(policy: policy)
            #expect(next.investigation?.investigation.question == previous.options[2].question)
            #expect(next.ballot == .opened(Sitting(at: time).next.id))
            let reserve = try await FluentTopicStore(database: app.db, now: { time }, schedule: .sessions)
                .nationalReserve(before: Sitting(at: time).next.id)
            #expect(reserve.entries.count == 2)
            #expect(reserve.available(on: Sitting.firstEdition(on: day + 2)).isEmpty)
            #expect(reserve.available(on: Sitting.firstEdition(on: day + 3)).count == 2)
        }
    }
}

extension DailyCycleTests {
    private struct Court: CitizenDesk {
        func decide(_ brief: CitizenBrief) async throws -> CitizenAnswer {
            #expect(brief.motion == .appeal)
            return CitizenAnswer(disposition: .affirmed, decision: "The original decree stands.",
                                 reason: "The objection arrived an hour too early.")
        }
    }

    @Test func aCitizenHearingUsesItsReservedSlotAndLeavesTheNextBallotIntact() async throws {
        try await withApp(configure: prepare) { app in
            let policy = try ConsultationPolicy(schedule: .sessions)
            func sitting(_ time: Double, refine: Bool = false) async throws -> RunDailyCycle.Result {
                var wake = cycle(app, at: time, schedule: .sessions)
                if refine { wake.refine = refinements(wake, in: app) }
                wake.hearMotion = HearCitizenMotion(docket: FluentCitizenRegister(database: app.db, now: { time })) { _ in Court() }
                return try await wake(policy: policy)
            }
            for offset in [-1800, -900, -600, -300, 0] { _ = try await sitting(start + Double(offset)) }
            let intake = FluentCitizenRegister(database: app.db, now: { start + 60 })
            let ticket = try await intake.file(.appeal, publicationID: 1)
            // The :15 ballot was already sealed when the filing arrived.
            #expect(ticket.bookedFor == Sitting(at: start + 1800).id)
            for offset in [300, 600] { _ = try await sitting(start + Double(offset)) }
            let before = try await sitting(start + 900)
            #expect(before.ballot == .reserved(ticket.bookedFor))
            let time = start + 1800
            for offset in [1200, 1500] { _ = try await sitting(start + Double(offset)) }
            let result = try await sitting(time)
            #expect(result.appointment?.ticket == ticket.ticket)
            #expect(result.hearing == nil)
            #expect(result.ballot == .opened(ticket.bookedFor + 1))
            #expect(try await sitting(time + 60, refine: true).refinement == nil)
            #expect(try await sitting(time + 300).hearing == .sealed)
            let waiting = try await sitting(time + 600, refine: true)
            #expect(waiting.hearing == nil)
            #expect(waiting.refinement == .adopted)
            #expect(try await intake.proceedings(for: 1).first?.answer == nil)
            #expect(try await CitizenFilingRecord.find(ticket.ticket, on: app.db)?.attempts == 1)
            #expect(try await PublishedDecreeRecord.query(on: app.db).count() == 3)
            #expect(try await ConsultationRecord.query(on: app.db).count() == 4)
            _ = try await sitting(time + 900)
            #expect(try await intake.proceedings(for: 1).first?.answer?.disposition == .affirmed)
        }
    }
}

extension DailyCycleTests {
    private struct NoGrounds: ReviewDesk {
        func examine(_ brief: ReviewBrief) async throws -> ReviewRecommendation { .noGrounds(reason: nil) }
    }

    @Test func exOfficioUsesOnlyTheLastSeatThenOpensTheNextOrdinaryBallot() async throws {
        try await withApp(configure: prepare) { app in
            let policy = try ConsultationPolicy(schedule: .sessions)
            func scheduled(at time: TimeInterval) -> RunDailyCycle {
                var wake = cycle(app, at: time, schedule: .sessions)
                let docket = FluentReviewDocket(database: app.db, now: { time })
                wake.reviewDecrees = ReviewDecrees(docket: docket) { _ in NoGrounds() }
                return wake
            }

            for offset in [0, 900, 1200, 1500] {
                _ = try await scheduled(at: start + Double(offset))(policy: policy)
            }
            let slot = Sitting(at: start + 2700)
            let before = try await scheduled(at: start + 1800)(policy: policy)
            #expect(before.investigation == nil)
            #expect(before.ballot == .reserved(slot.id))
            #expect(before.review == nil)
            for offset in [2100, 2400] { _ = try await scheduled(at: start + Double(offset))(policy: policy) }
            let result = try await scheduled(at: slot.start)(policy: policy)
            #expect(result.appointment?.procedure == .exOfficio)
            #expect(result.review == nil)
            #expect(result.ballot == .opened(slot.next.id))
            var early = scheduled(at: slot.start + 60)
            early.refine = refinements(early, in: app)
            #expect(try await early(policy: policy).refinement == nil)
            var signing = scheduled(at: slot.start + 300)
            signing.refine = refinements(signing, in: app)
            let replay = try await signing(policy: policy)
            #expect(replay.review == .sealed)
            #expect(replay.refinement == .adopted)
            #expect(replay.ballot == .existing(slot.next.id))
            #expect(try await PublishedDecreeRecord.query(on: app.db).count() == 2)
            #expect(try await AppointmentRecord.query(on: app.db).count() == 1)
            #expect(try await ConsultationRecord.query(on: app.db).count() == 3)
            #expect(try await MinisterialReviewRecord.query(on: app.db).first()?.closedAt == nil)
            _ = try await scheduled(at: slot.next.start)(policy: policy)
            #expect(try await MinisterialReviewRecord.query(on: app.db).first()?.resolution == .noGrounds(reason: nil))
        }
    }

    @Test func emptyMinisterialSeatFallsBackToOrdinaryVoting() async throws {
        try await withApp(configure: prepare) { app in
            let time = start + 1800
            var wake = cycle(app, at: time, schedule: .sessions)
            wake.reviewDecrees = ReviewDecrees(docket: FluentReviewDocket(database: app.db, now: { time })) { _ in
                Issue.record("No published record to examine")
                return NoGrounds()
            }
            let result = try await wake(policy: ConsultationPolicy(schedule: .sessions))
            #expect(result.ballot == .opened(Sitting(at: time).next.id))
            #expect(try await AppointmentRecord.query(on: app.db).count() == 0)
        }
    }
}

extension DailyCycleTests {
    private struct Orders: CitizenDesk {
        func decide(_ brief: CitizenBrief) async throws -> CitizenAnswer {
            brief.motion == .appeal ? ReviewTests.appeal : ReviewTests.clarification
        }
    }

    @Test func fourSittingsShareTheHourAndReleaseEachDecisionOnce() async throws {
        try await withApp(configure: prepare) { app in
            let policy = try ConsultationPolicy(schedule: .sessions)
            let original = PublishedDecreeRecord()
            original.reference = "MUA-DEC-42"
            original.title = "Can a shadow be taxed?"
            original.content = try ReviewTests.decree()
            try await original.create(on: app.db)
            let filings = FluentCitizenRegister(database: app.db, now: { start - 900 })
            _ = try await filings.file(.appeal, publicationID: 1)
            _ = try await filings.file(.clarification, publicationID: 1)
            let board = FluentSittingReader(database: app.db)

            @discardableResult
            func advance(_ offset: Double) async throws -> RunDailyCycle.Result {
                let time = start + offset
                var wake = cycle(app, at: time, schedule: .sessions)
                let docket = FluentCitizenRegister(database: app.db, now: { time })
                wake.hearMotion = HearCitizenMotion(docket: docket) { _ in Orders() }
                let reviews = FluentReviewDocket(database: app.db, now: { time })
                wake.reviewDecrees = ReviewDecrees(docket: reviews) { _ in
                    ReviewTests.Desk(recommendation: .issue(ReviewTests.conflict))
                }
                return try await wake(policy: policy)
            }

            try await advance(-900)
            let expected: [Procedure] = [.ordinary, .appeal, .clarification, .exOfficio]
            for (index, procedure) in expected.enumerated() {
                let offset = Double(index * 900)
                try await advance(offset + 2)
                let opening = try await board.board(at: start + offset + 3)
                #expect(opening.inSession.map(\.procedure) == [procedure])
                #expect(opening.inSession.first?.state == .referred)
                #expect(opening.decisions.count == index + 1)
                try await advance(offset + 301)
                try await advance(offset + 600)
                let pending = try await board.board(at: start + offset + 899)
                #expect(pending.inSession.first?.state == .sealed)
                #expect(pending.decisions.count == index + 1)
                let count = try await TreasuryEntryRecord.query(on: app.db).count()
                try await advance(offset + 899)
                #expect(try await TreasuryEntryRecord.query(on: app.db).count() == count)
            }

            let client = try app.testing()
            let sealed = try await client.sendRequest(.GET, "/decrees").body.string
            #expect(!sealed.contains("ex-officio-2"))
            try await advance(3600)
            try await advance(3601)
            let final = try await board.board(at: start + 3601)
            #expect(final.decisions.map(\.procedure) == [.exOfficio, .clarification, .appeal, .ordinary, .ordinary])
            let html = try await client.sendRequest(.GET, "/decrees").body.string
            for anchor in ["appeal", "clarification", "ex-officio-2"] {
                #expect(html.contains("/decrees/1#" + anchor))
            }
            #expect(try await CitizenFilingRecord.query(on: app.db).count() == 2)
            #expect(try await MinisterialReviewRecord.query(on: app.db).count() == 1)
        }
    }
}

extension DailyCycleTests {
    @Test func exhaustedCaseIsParkedOnceAndTheNextWinnerPublishes() async throws {
        try await withApp(configure: prepare) { app in
            let policy = try ConsultationPolicy(schedule: .sessions)
            let day = Sitting(at: start).id
            _ = try await cycle(app, at: start - 900, schedule: .sessions)(policy: policy)
            // The worker referred the file, then stopped before opening the next vote.
            let queue = FluentWinningCaseQueue(database: app.db, now: { start })
            _ = try await queue.prepareNext()
            let id = Investigation.id(forConsultation: day)
            let record = try #require(try await InvestigationRecord.find(id, on: app.db))
            record.modelUsage = OpenRouterPlanner.researchAllowance
            try await record.update(on: app.db)
            let before = try await TreasuryEntryRecord.query(on: app.db).count()
            let log = FluentInvestigationDiagnostics(database: app.db)

            for offset in [300, 600, 899] {
                let time = start + Double(offset)
                let wake = cycle(app, at: time, failSelection: true, schedule: .sessions,
                                 diagnostics: .init(record: log.record))
                let result = try await wake(policy: policy)
                #expect(result.ballot == (offset == 300 ? .opened(day + 1) : .existing(day + 1)))
                #expect(result.investigation == nil)
                #expect(try await ConsultationSchedule.find(day, on: app.db)?.suspension == .allowance)
            }
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == before)
            let incidents = try await InvestigationIncidentRecord.query(on: app.db).all()
            #expect(incidents.map(\.cause) == ["caseBudgetExceeded"])
            #expect(incidents.first?.day == day)
            let board = try await FluentSittingReader(database: app.db).board(at: start + 700)
            #expect(board.inSession.isEmpty && board.upcoming.first?.state == .voting)
            let html = try await app.testing().sendRequest(.GET, "/consultations/\(day)/progress").body.string
            #expect(html.contains("Proceedings suspended") && html.contains("data-suspended"))
            #expect(!html.contains("data-pending") && !html.contains("caseBudgetExceeded"))
            for offset in [900, 1200, 1500, 1800] {
                _ = try await cycle(app, at: start + Double(offset), schedule: .sessions)(policy: policy)
            }
            let publications = try await PublishedDecreeRecord.query(on: app.db).all()
            #expect(publications.compactMap { $0.content?.day } == [day + 1])
            let saved = try #require(try await InvestigationRecord.find(id, on: app.db))
            #expect(saved.progress == record.progress && saved.modelUsage == record.modelUsage)
            #expect(try await ConsultationSchedule.find(day, on: app.db)?.suspension == .allowance)
        }
    }

    @Test func sharedQuotaPauseResumesAtTheNextFundedSitting() async throws {
        try await withApp(configure: prepare) { app in
            let policy = try ConsultationPolicy(schedule: .sessions)
            _ = try await cycle(app, at: start - 900, schedule: .sessions)(policy: policy)
            let day = Sitting(at: start).id
            let ledger = try #require(try await ResearchBudgetRecord.query(on: app.db).first())
            let period = BudgetPeriod(Date(timeIntervalSince1970: start))
            ledger.ledger.modelCallsToday += ledger.ledger.availableCalls(in: period)
            try await ledger.update(on: app.db)
            let result = try await cycle(app, at: start + 600, schedule: .sessions)(policy: policy)
            #expect(result.ballot == .opened(day + 1) && result.investigation == nil)
            let entry = try #require(try await ConsultationSchedule.find(day, on: app.db))
            #expect(entry.suspension == nil && entry.nextAttempt == start + 900)
            let resumed = try await cycle(app, at: start + 900, schedule: .sessions)(policy: policy)
            #expect(resumed.investigation?.progress.isComplete == true)
            #expect(try await PublishedDecreeRecord.query(on: app.db).first()?.content?.day == day)
        }
    }

    @Test func aProviderInterruptionDoesNotCancelACitizenHearing() async throws {
        try await withApp(configure: prepare) { app in
            let policy = try ConsultationPolicy(schedule: .sessions)
            let original = PublishedDecreeRecord()
            original.reference = "MUA-DEC-42"
            original.title = "Can a shadow be taxed?"
            original.content = try ReviewTests.decree()
            try await original.create(on: app.db)
            let filings = FluentCitizenRegister(database: app.db, now: { start - 900 })
            let appeal = try await filings.file(.appeal, publicationID: 1)
            _ = try await cycle(app, at: start - 900, schedule: .sessions)(policy: policy)
            let time = start + 1200
            var wake = cycle(app, at: time, failAfterSearch: true, schedule: .sessions)
            wake.hearMotion = HearCitizenMotion(docket: FluentCitizenRegister(database: app.db, now: { time })) { _ in Court() }
            let result = try await wake(policy: policy)
            #expect(result.appointment?.ticket == appeal.ticket && result.hearing == .sealed)
            #expect(result.ballot == .opened(appeal.bookedFor + 1))
            let day = Sitting(at: start).id
            let pending = try #require(try await ConsultationSchedule.find(day, on: app.db))
            #expect(pending.suspension == nil)
            let retry = try await cycle(app, at: time + 300, schedule: .sessions)(policy: policy)
            #expect(retry.investigation?.previousStepCount == 3)
            #expect(try await ResearchBudgetRecord.query(on: app.db).first()?.ledger.searchesToday == 1)
        }
    }

    @Test func aBrokenSealDoesNotBlockTheNextReferral() async throws {
        try await withApp(configure: prepare) { app in
            let policy = try ConsultationPolicy(schedule: .sessions)
            for offset in [-900, 0, 300, 600] {
                _ = try await cycle(app, at: start + Double(offset), schedule: .sessions)(policy: policy)
            }
            let day = Sitting(at: start).id
            #expect(try await ConsultationSchedule.find(day, on: app.db)?.ready == true)
            let record = try #require(try await InvestigationRecord.find(Investigation.id(forConsultation: day), on: app.db))
            record.progress = .pending
            try await record.update(on: app.db)
            let result = try await cycle(app, at: start + 900, schedule: .sessions)(policy: policy)
            #expect(result.ballot == .opened(day + 2))
            #expect(try await ConsultationSchedule.find(day, on: app.db)?.suspension == .invalidRecord)
            #expect(try await InvestigationRecord.find(Investigation.id(forConsultation: day + 1), on: app.db) != nil)
            #expect(try await PublishedDecreeRecord.query(on: app.db).count() == 0)
        }
    }
}
