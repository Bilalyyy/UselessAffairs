import Fluent
import Foundation
import Testing
import VaporTesting
@testable import UselessAffairs

actor RecordingEditor: GazetteEditor {
    enum Action { case first, pass, invalid }
    let action: Action
    private(set) var readings: [[GazetteCandidate]] = []

    init(_ action: Action = .first) { self.action = action }

    func choose(from candidates: [GazetteCandidate]) -> Int? {
        readings.append(candidates)
        return switch action {
        case .first: candidates.first?.publicationID
        case .pass: nil
        case .invalid: -1
        }
    }
}

struct GazetteTests {
    private let morning = 8.0 * 3600
    private let afternoon = 16.0 * 3600

    private func prepare(_ app: Application) async throws {
        try await configureDatabase(app)
        try await app.autoMigrate()
        for id in 1...3 {
            let record = PublishedDecreeRecord()
            record.reference = PublishedDecree.reference(for: id)
            record.title = "May clock \(id) take a day off?"
            record.content = try Decree.gazetteRuling(id)
            try await record.create(on: app.db)
            try await FluentCommunicationOutbox.nominate(
                publicationID: record.requireID(), issuedAt: Date(timeIntervalSince1970: 3600),
                target: .init(channel: "test-page", mode: .draft), on: app.db
            )
        }
    }

    private func office(_ app: Application, page: RecordingPage, editor: RecordingEditor, at time: Double,
                        schedule: GazetteSchedule = .daily) async -> PrepareCommunications {
        var office = await page.office(app, at: time, schedule: schedule)
        office.gazette = SelectGazette(schedule: schedule, store: FluentGazetteStore(database: app.db, now: { time })) {
            editor
        }
        return office
    }

    @Test func onlyOneOrTwoFixedWindowsAreAllowed() throws {
        #expect(try GazetteSchedule(setting: nil) == .daily)
        #expect(try GazetteSchedule(setting: "2") == .twiceDaily)
        for value in ["", "0", "-1", "3"] {
            #expect(throws: CommunicationError.invalidConfiguration) { try GazetteSchedule(setting: value) }
        }
        #expect(GazetteSchedule.daily.window(at: morning - 1) == nil)
        #expect(GazetteSchedule.daily.window(at: morning)?.end == afternoon)
        #expect(GazetteSchedule.daily.window(at: afternoon) == nil)
        #expect(GazetteSchedule.twiceDaily.window(at: afternoon)?.end == 86_400)
        #expect(GazetteSchedule.twiceDaily.window(at: 86_400) == nil)
    }

    @Test func twoWindowsNeverRepeatADecreeOrUpgradeADraft() async throws {
        try await withApp(configure: prepare) { app async throws -> Void in
            let page = RecordingPage()
            let editor = RecordingEditor()
            let first = await office(app, page: page, editor: editor, at: morning)
            async let a = first()
            async let b = first()
            let reports = try await [a, b]
            #expect(reports.map(\.drafted).reduce(0, +) == 1)
            let daily = await office(app, page: page, editor: editor, at: afternoon)
            #expect(try await daily().drafted == 0)
            var second = await office(app, page: page, editor: editor, at: afternoon, schedule: .twiceDaily)
            second.mode = .publish
            #expect(try await second().drafted == 1)
            #expect(try await second().drafted == 0)
            let choices = await editor.readings.map { $0.map(\.publicationID) }
            #expect(choices == [[3, 2, 1], [2, 1]])
            #expect(await page.submissions.isEmpty)
            #expect(try await TreasuryEntryRecord.query(on: app.db).filter(\.$phase == .communications).count() == 2)
            let tomorrow = await office(app, page: page, editor: editor, at: morning + 86_400)
            #expect(try await tomorrow().drafted == 0)
            #expect(await editor.readings.count == 2)
        }
    }

    @Test(arguments: [RecordingEditor.Action.pass, .invalid])
    func silenceAndInvalidChoicesNeverRepeatTheCall(action: RecordingEditor.Action) async throws {
        try await withApp(configure: prepare) { app async throws -> Void in
            let editor = RecordingEditor(action)
            let page = RecordingPage()
            let first = await office(app, page: page, editor: editor, at: morning)
            if action == .invalid {
                await #expect(throws: CommunicationError.invalidReservation) { try await first() }
            } else {
                #expect(try await first().drafted == 0)
            }
            let retry = await office(app, page: page, editor: editor, at: morning + 300)
            #expect(try await retry().drafted == 0)
            #expect(await editor.readings.count == 1)
            #expect(await page.reads == 0)
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 1)
        }
    }

    @Test func aDeferredDeliveryCanResumeWithoutAnotherModelCall() async throws {
        try await withApp(configure: prepare) { app async throws -> Void in
            let editor = RecordingEditor()
            let page = RecordingPage()
            await page.simulateFailure(read: true)
            let first = await office(app, page: page, editor: editor, at: morning)
            await #expect(throws: CommunicationError.invalidChannel) { try await first() }
            await page.simulateFailure()
            let retry = await page.office(app, at: morning + 300)
            #expect(try await retry().drafted == 1)
            #expect(await editor.readings.count == 1)
        }
    }

    @Test func reducingTheDailyLimitStopsPendingAfternoonDeliveries() async throws {
        try await withApp(configure: prepare) { app async throws -> Void in
            let editor = RecordingEditor()
            let page = RecordingPage()
            await page.simulateFailure(read: true)
            let first = await office(app, page: page, editor: editor, at: afternoon, schedule: .twiceDaily)
            await #expect(throws: CommunicationError.invalidChannel) { try await first() }
            await page.simulateFailure()
            let time = afternoon + 300
            let retry = await page.office(app, at: time)
            #expect(try await retry().drafted == 0)
            #expect(await page.reads == 1)
            let event = PressEvent.decree(publicationID: 3)
            #expect(try await !retry.outbox.reserve(event, channel: page.channelID, mode: .draft, at: time))
            let enabled = await page.office(app, at: time, schedule: .twiceDaily)
            #expect(try await enabled().drafted == 1)
            #expect(await editor.readings.count == 1)
        }
    }

    @Test func lowAllowanceDefersTheEditionUntilTheNextRelease() async throws {
        try await withApp(configure: prepare) { app async throws -> Void in
            let editor = RecordingEditor()
            let page = RecordingPage()
            let period = BudgetPeriod(Date(timeIntervalSince1970: morning))
            let budget = ResearchBudgetRecord()
            budget.id = period.month
            let released = ResearchBudget().availableCalls(in: period)
            budget.ledger = ResearchBudget(day: period.day, modelCallsToday: released - 2)
            try await budget.create(on: app.db)
            let first = await office(app, page: page, editor: editor, at: morning)
            #expect(try await first().drafted == 0)
            #expect(await editor.readings.isEmpty)
            #expect(try await GazetteRecord.query(on: app.db).count() == 0)
            let later = await office(app, page: page, editor: editor, at: morning + Sitting.seconds)
            #expect(try await later().drafted == 1)
        }
    }

    @Test func aLateReplyCannotBeCarriedToTheNextEdition() async throws {
        try await withApp(configure: prepare) { app async throws -> Void in
            let window = try #require(GazetteSchedule.daily.window(at: morning))
            let target = NoticeTarget(channel: "test-page", mode: .publish)
            let early = FluentGazetteStore(database: app.db, now: { morning })
            let choices = try await early.reserve(window, channel: target.channel)
            let choice = try #require(choices.first)
            let late = FluentGazetteStore(database: app.db, now: { afternoon })
            #expect(try await !late.finish(window, choice: choice, target: target))
            #expect(try await FluentCommunicationOutbox(database: app.db).pending(at: afternoon) == nil)
        }
    }

    @Test func theEditorCanOnlyPickAnOfferedIDOrPass() async throws {
        let gateway = try SpriteGateway(discovery: """
        {"match":"connected","connector":{"provider":"openrouter","gateway_base_url":"http://sprite.internal/v1/gateway/openrouter/test"}}
        """)
        let decree = try Decree.gazetteRuling(17)
        let entry = PublishedDecree(publicationID: 17, reference: "MUA-DEC-17", title: "May a clock take a day off?", content: decree)
        let candidate = try #require(GazetteCandidate(entry, at: decree.issuedAt.timeIntervalSince1970))
        func desk(_ args: String, model: String = "test/model:free") throws -> OpenRouterGazetteEditor {
            let transport = SpriteTransport { request, _ in
                #expect(request.url == gateway.endpoint)
                var data = Data()
                for try await chunk in try #require(request.body) { data.append(contentsOf: chunk.readableBytesView) }
                let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
                let provider = try #require(body["provider"] as? [String: Any])
                #expect(provider["allow_fallbacks"] as? Bool == false)
                #expect(provider["max_price"] as? [String: Int] == ["request": 0, "prompt": 0, "completion": 0])
                let messages = try #require(body["messages"] as? [[String: String]])
                let input = try #require(messages.last?["content"])
                #expect(input.contains(candidate.question) && input.contains(candidate.decision))
                let call: [String: Any] = ["type": "function", "function": ["name": "select_decree", "arguments": args]]
                let choice: [String: Any] = ["finish_reason": "tool_calls", "message": ["tool_calls": [call]]]
                return (200, try JSONSerialization.data(withJSONObject: [
                    "choices": [choice], "usage": ["cost": 0, "total_tokens": 500]
                ] as [String: Any]))
            }
            return try OpenRouterGazetteEditor(model: model, gateway: gateway, transport: transport)
        }
        #expect(throws: ConnectorError.freeModelRequired) { try desk("{}", model: "test/paid") }
        #expect(try await desk(#"{"id":"17"}"#).choose(from: [candidate]) == 17)
        #expect(try await desk(#"{"id":"pass"}"#).choose(from: [candidate]) == nil)
        for invalid in [#"{"id":"18"}"#, #"{"id":"17","text":"Unverified post"}"#] {
            await #expect(throws: ConnectorError.invalidToolCall) {
                try await desk(invalid).choose(from: [candidate])
            }
        }
    }
}
