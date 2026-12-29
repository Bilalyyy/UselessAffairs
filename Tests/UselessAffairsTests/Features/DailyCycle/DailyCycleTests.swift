import Fluent
import Foundation
import Testing
import VaporTesting
@testable import UselessAffairs

struct DailyCycleTests {
    // The HTTP views use the wall clock. Keep the simulated election in the past.
    private let day = 20_000
    private var start: TimeInterval { Double(day * 86_400 + 3_600) }

    private struct Desk: EditorialDesk {
        var qualifying = 8
        var verifiedIDs: Set<Int>?

        func propose(_ brief: ProposalBrief) async throws -> [Topic] {
            (0..<brief.count).map { index in
                let subject = "clock-\(brief.day)-\(index)"
                return Topic(
                    question: "Does \(subject) deserve an extra hour?", subject: subject,
                    domain: "domain \(index)", method: "method \(index)", angle: "angle \(index)",
                    query: "mechanism \(subject)",
                    debate: Debate(thesis: "Timekeeping deserves compensation.",
                                   antithesis: "Rest would compromise punctuality.")
                )
            }
        }

        func review(_ topics: [Topic], precedents: [[String]]) async throws -> [TopicReview] {
            topics.indices.map { id in
                TopicReview(id: id, safe: id < qualifying, duplicate: false,
                            scores: [21, 16, 15, 11, 9, 7], reason: "Reviewed")
            }
        }

        func verify(_ edition: TopicEdition, ids: [Int]) async throws -> [EvidenceReview] {
            ids.map { EvidenceReview(id: $0, source: verifiedIDs?.contains($0) == false ? 0 : 1, reason: "Lead checked") }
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
            if plan.facts["screeningSourceCount"] == 0 {
                if plan.sources.isEmpty {
                    #expect(plan.choices == [.searchWeb])
                    #expect(plan.queries.count == 1)
                    #expect(budget.remainingToolCalls == 20)
                    return PlannerDecision(query: "clock drift", usage: usage)
                }
                #expect(plan.choices.contains(.citeSources))
                return PlannerDecision(finding: WebFinding(
                    summary: "The lost hour shall be restored.", citations: [1],
                    reason: "The clock has established a right to compensation.", position: .thesis
                ), usage: usage)
            }
            if plan.queries.count == 1 {
                #expect(plan.choices == [.searchWeb])
                return PlannerDecision(query: "clock drift", usage: usage)
            }
            if failAfterSearch { throw ConnectorError.transportFailure }
            #expect(plan.queries.count == 2)
            return PlannerDecision(finding: WebFinding(
                summary: "No further hour is granted.", citations: [1, 2],
                reason: "Punctuality prevails over compensation.", position: .antithesis
            ), usage: usage)
        }
    }

    private func prepare(_ app: Application) async throws {
        try await configure(app)
        try await app.autoMigrate()
    }

    private func cycle(
        _ app: Application, at time: TimeInterval, qualifying: Int = 8,
        failAfterSearch: Bool = false, failSelection: Bool = false, verifiedIDs: Set<Int>? = nil,
        schedule: BallotSchedule = .duration, noticeTarget: NoticeTarget? = nil
    ) -> RunDailyCycle {
        let clock: @Sendable () -> TimeInterval = { time }
        let store = FluentTopicStore(database: app.db, now: clock, schedule: schedule)
        let select = SelectDailyTopics(store: store, desk: Desk(qualifying: qualifying, verifiedIDs: verifiedIDs),
                                       search: Search())
        let polls = FluentConsultations(database: app.db, noticeTarget: noticeTarget, now: clock)
        let queue = FluentWinningCaseQueue(database: app.db, noticeTarget: noticeTarget, now: clock)
        let cases = FluentInvestigationStore(database: app.db, now: clock)
        let worker = RunDueInvestigation(queue: queue) { item in
            let planner = Planner(failAfterSearch: failAfterSearch)
            let limits = try item.limits(modelAllowance: OpenRouterPlanner.researchAllowance,
                                        perCall: planner.maximumUsagePerCall)
            return RunInvestigation(planner: planner, store: cases, limits: limits, webSearch: Search())
        }
        return RunDailyCycle(ballots: polls, editions: store, select: { day in
            if failSelection { throw ConnectorError.connectorUnavailable }
            return try await select(day: day)
        }, investigate: worker, now: clock)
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
            #expect(decree.content?.sources == ["https://example.org/mechanism", "https://example.org/drift"])
            let replay = try await cycle(app, at: poll.closes + 1, failSelection: true)(policy: policy)
            #expect(replay.ballot == .existing(day + 1))
            #expect(replay.investigation == nil)
            #expect(try await PublishedDecreeRecord.query(on: app.db).count() == 1)
            #expect(try await ConsultationSchedule.query(on: app.db).count() == 1)
            let ledger = try #require(try await ResearchBudgetRecord.query(on: app.db).first())
            #expect(ledger.ledger.searchesToday == 4)
            #expect(ledger.ledger.modelCallsToday == 5)

            // The next edition has already spent credits on the winner's filing day.
            // Its consultation and research belong to a different case.
            let treasury = FluentTreasury(database: app.db)
            let journal = try await treasury.journal(for: "consultation-\(day)")
            #expect(journal.reservations.map(\.number) == Array(1...9))
            let spending = CaseExpenditure(journal)
            #expect(spending.selection == 10_500)
            #expect(spending.investigation == 4_500)
            #expect(spending.consultation == 510)
            #expect(spending.publication == 250)
            #expect(spending.total == 15_760)
            #expect(journal.charges.map(\.service) == [.opening, .counting, .publication])
            #expect(journal.reservations.filter { $0.resource == .search }.count == 4)
            #expect(journal.reservations.filter { $0.resource == .deliberation }.count == 5)
            let next = try await treasury.journal(for: "consultation-\(day + 1)")
            #expect(CaseExpenditure(next).total == 11_000)
            let publicationID = try decree.requireID()
            let register = try await app.testing().sendRequest(.GET, "/decrees")
            #expect(register.body.string.contains("class=\"register-card\" href=\"/decrees/\(publicationID)\""))
            #expect(register.body.string.contains("Opposition upheld · M$ 15,760"))
            #expect(!register.body.string.contains("Statement of reasons"))
            try await app.testing().test(.GET, "/decrees/\(publicationID)", afterResponse: { response async in
                let html = response.body.string
                #expect(response.status == .ok)
                #expect(html.contains("Preliminary assessment · M$ 10,500"))
                #expect(html.contains("Investigation · M$ 4,500"))
                #expect(html.contains("Total recorded · M$ 15,760"))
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
            #expect(html.contains("Total expenditure</dt><dd>M$ 15,760</dd>"))
            #expect(html.contains("Sources cited</dt><dd>2"))
            #expect(html.contains("Ballots accepted</dt><dd>1"))
            #expect(html.contains("Ministerial deliberations</dt><dd>M$ 5,000</dd>"))
            #expect(html.contains("Research expenditure</dt><dd>M$ 10,000</dd>"))
            #expect(html.contains("Includes M$ 510 in electoral expenses and M$ 250 in publication costs."))
            #expect(!html.contains("Deliberations reserved"))
            #expect(!html.contains("Searches reserved"))
            #expect(!html.contains("M$ 10,500"))
            #expect(!html.contains("clock drift"))
            #expect(!html.contains("name=\"token\""))
        }
    }

    @Test func appealedWinnerNeedsFreshEvidenceAndCannotRepeatTheRejectedQuery() async throws {
        try await withApp(configure: prepare) { app in
            let policy = try ConsultationPolicy(duration: "60")
            let wake = cycle(app, at: start, verifiedIDs: [3, 4])
            _ = try await wake(policy: policy)
            let polls = FluentConsultations(database: app.db, now: { start + 1 })
            let poll = try #require(try await polls.latestPoll())
            #expect(poll.options.map(\.id) == [3, 4, 0])
            #expect(poll.options.last?.admission == .appeal)
            #expect(try await polls.vote(day: day, candidate: 0, marker: "citizen") == .accepted)
            let edition = try await wake.editions.load(day: day)
            #expect(edition.searchesUsed == 5)
            #expect(edition.attempts == 4)
            let counted = try #require(try await polls.latestPoll())
            let item = try WinningCase(poll: counted, edition: edition, now: poll.closes)
            #expect(item.initial.actions == [.assessQuestion])
            #expect(item.initial.sources.isEmpty)
            #expect(!item.initial.acceptsWebEvidence(.requested(edition.topics[0].query), requiresInquiry: true))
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

    @Test func recalledRunnerUpKeepsItsReceiptAcrossRestartsWithoutASecondDebit() async throws {
        try await withApp(configure: prepare) { app in
            let policy = try ConsultationPolicy(duration: "60")
            let polls = FluentConsultations(database: app.db, now: { start + 1 })
            _ = try await cycle(app, at: start)(policy: policy)
            let original = try #require(try await polls.latestPoll())
            for (i, id) in [0, 2, 0].enumerated() {
                _ = try await polls.vote(day: day, candidate: id, marker: "citizen-\(i)")
            }
            _ = try await cycle(app, at: original.closes)(policy: policy)
            let recallDay = day + 3
            let later = start + 3 * 86_400
            let desk = cycle(app, at: later, verifiedIDs: [3, 4])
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
            #expect(progress.queries.first == "mechanism clock-\(day)-2")
            #expect(progress.sources.map(\.url) == ["https://example.org/mechanism", "https://example.org/drift"])
            let journal = try await FluentTreasury(database: app.db).journal(for: "consultation-\(recallDay)")
            #expect(journal.reservations.count { $0.resource == .search } == 6)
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
            _ = try await cycle(app, at: start)(policy: policy)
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
            _ = try await cycle(app, at: start)(policy: policy)
            _ = try await cycle(app, at: start + 60)(policy: policy)
            let later = start + 7 * 86_400
            let wake = cycle(app, at: later, qualifying: 1)
            let result = try await wake(policy: policy)
            #expect(result.ballot == .opened(day + 7))
            let frozen = try await wake.editions.load(day: day + 7)
            #expect(frozen.slate.count == 3)
            #expect(frozen.topics.count == TopicEdition.batchSize + 2)
            #expect(frozen.attempts == 3)
            #expect(frozen.searchesUsed == 1)
            #expect(frozen.remainingInvestigationCredits == 24)
            #expect(frozen.admissions?.count == 2)
            #expect(frozen.shortlist?.first == 0)
            let history = try await wake.editions.history(before: day + 8)
            #expect(history.filter { $0.day == day + 7 }.map(\.topic) == frozen.slate)
        }
    }

    @Test func publicModeFollowsBothTheOpeningAndTheDecree() async throws {
        try await withApp(configure: prepare) { app in
            let policy = try ConsultationPolicy(firstDuration: "60")
            let page = RecordingPage()
            for time in [start, start + 60] {
                _ = try await cycle(app, at: time, noticeTarget: .init(channel: page.channelID, mode: .publish))(policy: policy)
                var office = await page.office(app, at: time)
                office.mode = .publish
                office.verifyRecord = { _, _ in }
                #expect((try await office()).submitted == 1)
                #expect((try await office()).submitted == 0)
            }
            let notices = await page.submissions
            try #require(notices.count == 2)
            #expect(notices[0].hasSuffix("/consultations/\(day)"))
            #expect(notices[1].hasSuffix("/decrees/1"))
            #expect(await page.drafts.isEmpty)
        }
    }

    @Test func publicCommunicationsFollowCommittedEventsWithoutBuyingMoreResearch() async throws {
        try await withApp(configure: prepare) { app in
            let policy = try ConsultationPolicy(firstDuration: "60")
            let page = RecordingPage()
            _ = try await cycle(app, at: start)(policy: policy)
            let opening = await page.office(app, at: start)
            #expect((try await opening()).drafted == 1)
            #expect((try await opening()).drafted == 0)
            _ = try await cycle(app, at: start + 60)(policy: policy)
            let ledger = try #require(try await ResearchBudgetRecord.query(on: app.db).first()?.ledger)
            let publication = await page.office(app, at: start + 61)
            #expect((try await publication()).drafted == 1)
            #expect((try await publication()).drafted == 0)
            let drafts = await page.drafts
            try #require(drafts.count == 2)
            #expect(drafts[0].contains("/consultations/\(day)"))
            #expect(drafts[1].contains("MUA-DEC-\(day)"))
            #expect(drafts[1].contains("No further hour is granted."))
            #expect(drafts[1].contains("/decrees/1"))
            #expect(!drafts[1].contains("clock drift"))
            let journal = try await FluentTreasury(database: app.db).journal(for: "consultation-\(day)")
            #expect(drafts[1].contains(ministerialAmount(CaseExpenditure(journal).total)))
            let after = try #require(try await ResearchBudgetRecord.query(on: app.db).first()?.ledger)
            #expect(after.modelCallsToday == ledger.modelCallsToday)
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
            #expect(try await ResearchBudgetRecord.query(on: app.db).first()?.ledger.searchesToday == 4)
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
            let notices = try await FluentCommunicationOutbox(database: app.db).pending(at: start)
            #expect(notices.map(\.event) == (qualifying == 3 ? [.decree(publicationID: 1)] : []))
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
            await #expect(throws: ConnectorError.transportFailure) {
                try await cycle(app, at: ballot.closes, failAfterSearch: true)(policy: policy)
            }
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
            await #expect(throws: ConnectorError.transportFailure) {
                try await cycle(app, at: start, failAfterSearch: true)(policy: policy)
            }
            let early = try await cycle(app, at: start + 299)(policy: policy)
            #expect(early.investigation == nil)
            let retry = try await cycle(app, at: start + 300)(policy: policy)
            #expect(retry.investigation?.previousStepCount == 5)
            let journal = try await FluentTreasury(database: app.db).journal(for: "consultation-\(day)")
            #expect(CaseExpenditure(journal).investigation == 5_500)
            #expect(journal.reservations.filter { $0.resource == .search }.count == 4)
            #expect(try await PublishedDecreeRecord.query(on: app.db).count() == 1)
            #expect(try await ResearchBudgetRecord.query(on: app.db).first()?.ledger.searchesToday == 4)
        }
    }

    @Test func interruptedSelectionResumesBeforeOpeningWithoutRebuyingEvidence() async throws {
        try await withApp(configure: prepare) { app in
            let store = FluentTopicStore(database: app.db, now: { start })
            let select = SelectDailyTopics(store: store, desk: Desk(), search: Search())
            for _ in 0..<3 { _ = try await select(day: day, oneStep: true) }
            let partial = try await store.load(day: day)
            #expect(partial.searchesUsed == 1)
            let wake = try await cycle(app, at: start + 60)(policy: .init())
            #expect(wake.ballot == .opened(day))
            let ledger = try #require(try await ResearchBudgetRecord.query(on: app.db).first())
            #expect(ledger.ledger.searchesToday == 3)
            #expect(ledger.ledger.modelCallsToday == 3)
        }
    }

    @Test func midnightBetweenSelectionAndOpeningCannotCreateAStaleBallot() async throws {
        try await withApp(configure: prepare) { app in
            let current = cycle(app, at: start)
            let midnight = Double(day + 1) * 86_400
            let polls = FluentConsultations(database: app.db, now: { midnight })
            // The UTC date changes between selection and the opening transaction.
            let wake = RunDailyCycle(ballots: polls, editions: current.editions, select: current.select,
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

            await #expect(throws: InvestigationError.modelBudgetExceeded) {
                try await cycle(app, at: late)(policy: policy)
            }
            let publication = try #require(try await PublishedDecreeRecord.query(on: app.db).first())
            #expect(publication.content?.day == day)
            #expect(publication.content?.outcome == .ruling)
            #expect(try await TopicRecord.query(on: app.db).count() == 1)
            #expect(try await ConsultationSchedule.query(on: app.db).count() == 0)
        }
    }

    @Test func failedSelectionDoesNotBlockThePreviousWinner() async throws {
        try await withApp(configure: prepare) { app in
            let policy = try ConsultationPolicy()
            _ = try await cycle(app, at: start)(policy: policy)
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

        func rewrite(_ brief: ReserveRefinement) async throws -> Topic {
            if failDraft { throw ConnectorError.transportFailure }
            #expect(brief.targets == ["publicBenefit"])
            let topic = brief.original
            return Topic(question: "May an hour lost by a clock be claimed as overtime?", subject: topic.subject,
                         domain: topic.domain, method: topic.method, angle: "overtime", query: topic.query,
                         debate: topic.debate)
        }

        func compare(_ first: Topic, _ second: Topic, precedents: [String]) async throws -> [TopicReview] {
            [first, second].enumerated().map { id, topic in
                #expect(!precedents.contains(topic.question))
                let revised = topic.angle == "overtime"
                return TopicReview(id: id, safe: true, duplicate: reject && revised,
                                   scores: revised ? [2, 2, 2, 1, 12, 8, 12] : [10, 2, 2, 1, 12, 8, 12],
                                   reason: "Reviewed")
            }
        }
    }

    private func refinementWake(_ app: Application, desk: Refiner) async throws -> RunDailyCycle {
        let policy = try ConsultationPolicy(firstDuration: "60")
        _ = try await cycle(app, at: start)(policy: policy)
        let time = start + 86_400
        var wake = cycle(app, at: time)
        wake.refine = RefineReserve(editions: wake.editions,
                                    store: FluentRefinementStore(database: app.db, now: { time })) { desk }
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
            #expect(edition.topics[record.candidate] == record.job.original)
            let reserve = try await wake.editions.nationalReserve(before: day + 2)
            #expect(reserve.entries.first?.topic == revised)
            #expect(reserve.entries.first?.score == 87)
            #expect(reserve.available(on: day + 2).isEmpty)
            #expect(try await wake(policy: policy).refinement == nil)
            let treasury = FluentTreasury(database: app.db)
            let journal = try await treasury.journal(for: "refinement-\(day + 1)")
            #expect(journal.reservations.map(\.phase) == [.refinement, .refinement])
            #expect(CaseExpenditure(journal).refinement == 2_000)
            #expect(CaseExpenditure(journal).searches.units == 0)
            let reader = FluentRefinementReportReader(database: app.db)
            let date = Date(timeIntervalSince1970: start + 86_400)
            let annual = try #require(try await reader.annualReport(at: date))
            #expect(annual.adopted == 1 && annual.referred == 1 && annual.retained == 0)
            #expect(annual.commitments == 2_000)
            #expect(try await reader.annualReport(at: date.addingTimeInterval(366 * 86_400)) == nil)
            let third = cycle(app, at: start + 3 * 86_400, verifiedIDs: [3, 4])
            _ = try await third(policy: policy)
            let frozen = try await third.editions.load(day: day + 3)
            let id = try #require(frozen.shortlist?.first { frozen.topics[$0] == revised })
            #expect(frozen.admissions?[id]?.route == .recall(day: day, candidate: record.candidate))
            guard case .verified = frozen.screening(for: id) else {
                Issue.record("Lost research receipt")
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
            archived["targets"] = ["feasibility", "appeal"]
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
            job.comparison = try await Refiner().compare(job.original, draft, precedents: [])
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
                try await store.reserve(expired, search: nil, quota: nil)
            }
            let ballots = FluentConsultations(database: app.db, now: { cutoff })
            await #expect(throws: EditorialError.staleEdition) {
                try await ballots.openToday(day: expired.day, policy: .init(schedule: .paris))
            }
            #expect(try await ResearchBudgetRecord.query(on: app.db).count() == 0)
        }
    }
}
