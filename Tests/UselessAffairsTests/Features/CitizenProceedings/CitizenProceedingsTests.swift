import AsyncHTTPClient
import Fluent
import Foundation
import NIOCore
import Testing
import VaporTesting
@testable import UselessAffairs

struct CitizenProceedingsTests {
    private let hour = Double(20_000 * 86_400 + 3600)

    private func prepare(_ app: Application) async throws {
        try await configure(app, policy: ConsultationPolicy(schedule: .sessions))
        try await app.autoMigrate()
        let row = PublishedDecreeRecord()
        row.reference = "MUA-DEC-42"
        row.title = "Does a person waiting alone constitute a queue?"
        row.content = try Self.decree()
        try await row.create(on: app.db)
        let other = PublishedDecreeRecord()
        other.title = "Title only"
        other.reference = "MUA-DEC-43"
        try await other.create(on: app.db)
    }

    private static func decree() throws -> Decree {
        let json = """
        {"day":42,"issuedAt":0,"outcome":"ruling","decision":"A queue requires two persons.",
         "reason":"No one can be behind oneself.","sources":[],
         "debate":{"thesis":"First place exists from arrival.","antithesis":"Two places are required."},
         "reply":"A person cannot occupy two places at once."}
        """
        return try JSONDecoder().decode(Decree.self, from: Data(json.utf8))
    }

    private struct Desk: CitizenDesk {
        var failure: (any Error)? = nil
        func decide(_ brief: CitizenBrief) async throws -> CitizenAnswer {
            if let failure { throw failure }
            #expect(brief.decree.day == 42)
            if brief.motion == .appeal {
                return CitizenAnswer(disposition: .reversed, decision: "The first person constitutes a queue.",
                                     reason: "Requiring a second person would leave first place vacant.")
            }
            return CitizenAnswer(disposition: .clarified, decision: "A hat does not qualify as a second person.",
                                 reason: "It is incapable of arriving independently.")
        }
    }

    @Test func browserCanOnlyBookCollectiveMotionsOnCompleteDecrees() async throws {
        try await withApp(configure: prepare) { app in
            let client = try app.testing()
            let page = try await client.sendRequest(.GET, "/decrees/1")
            let appeal = "/decrees/1/proceedings/appeal"
            let clarify = "/decrees/1/proceedings/clarification"
            #expect(page.body.string.contains(appeal) && page.body.string.contains(clarify))
            #expect(page.body.string.contains("href=\"#proceedings\""))
            #expect(page.headers.first(name: "Content-Security-Policy")?.contains("form-action 'self'") == true)
            #expect(page.headers.first(name: "Set-Cookie") == nil)
            let headers: HTTPHeaders = ["Origin": PublicOrigin.configured?.value ?? "https://example.org",
                                        "Sec-Fetch-Site": "same-origin"]
            let forged = try await client.sendRequest(.POST, appeal, headers: ["Sec-Fetch-Site": "cross-site"])
            #expect(forged.status == .forbidden)
            let injection = try await client.sendRequest(.POST, appeal, headers: headers, body: ByteBuffer(string: "text=other"))
            #expect(injection.status == .badRequest)
            for path in ["/decrees/1/proceedings/exOfficio", "/decrees/2/proceedings/appeal", "/decrees/3/proceedings/appeal"] {
                let rejected = try await client.sendRequest(.POST, path, headers: headers)
                #expect(rejected.status == .notFound)
            }
            #expect(try await AppointmentRecord.query(on: app.db).count() == 0)
            for path in [appeal, appeal, clarify] {
                let response = try await client.sendRequest(.POST, path, headers: headers)
                #expect(response.status == .seeOther)
                let anchor = path == appeal ? "appeal" : "clarification"
                #expect(response.headers.first(name: "Location") == "/decrees/1#" + anchor)
            }
            let filed = try await client.sendRequest(.GET, "/decrees/1")
            #expect(filed.body.string.contains("Scheduled · "))
            #expect(!filed.body.string.contains(#"<form method="post""#))
            #expect(filed.body.string.contains("Check hearing status"))
            #expect(!filed.body.string.contains(#"class="order-reasons""#))
            #expect(try await AppointmentRecord.query(on: app.db).count() == 2)
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 0)
            #expect(try await ResearchBudgetRecord.query(on: app.db).count() == 0)
        }
    }

    @Test func configuredOriginIsRequiredEvenWhenFetchMetadataClaimsSameOrigin() async throws {
        struct MissingDecree: CitizenFilingWriter {
            func file(_ motion: CitizenMotion, publicationID: Int) async throws -> Appointment {
                throw ConsultationError.unavailable
            }
        }
        let origin = try #require(PublicOrigin("https://ministry.example.org"))
        try await withApp(configure: { app in
            try app.register(collection: CitizenActionController(writer: MissingDecree(), origin: origin))
        }) { app in
            let client = try app.testing()
            let path = "/decrees/1/proceedings/appeal"
            let missing = try await client.sendRequest(.POST, path, headers: ["Sec-Fetch-Site": "same-origin"])
            #expect(missing.status == .forbidden)
            let other = try await client.sendRequest(.POST, path, headers: [
                "Sec-Fetch-Site": "same-origin", "Origin": "https://other.example.org"
            ])
            #expect(other.status == .forbidden)
            let valid = try await client.sendRequest(.POST, path, headers: ["Origin": origin.value])
            #expect(valid.status == .notFound)
        }
    }

    @Test func concurrentFilingsAndWakesShareOneOrderAndOneDebit() async throws {
        try await withApp(configure: prepare) { app in
            let intake = FluentCitizenRegister(database: app.db, now: { hour })
            async let a = intake.file(.appeal, publicationID: 1)
            async let b = intake.file(.appeal, publicationID: 1)
            let pair = try await [a, b]
            #expect(pair[0] == pair[1])
            let second = try await intake.file(.clarification, publicationID: 1)
            #expect(second.bookedFor == pair[0].bookedFor + 1)
            #expect(try await intake.next() == nil)
            let agenda = FluentSessionAgenda(database: app.db, now: { hour + 900 })
            #expect(try await agenda.callNext()?.ticket == pair[0].ticket)
            let docket = FluentCitizenRegister(database: app.db, now: { hour + 900 })
            let worker = HearCitizenMotion(docket: docket) { _ in Desk() }
            async let x = worker()
            async let y = worker()
            let results = try await [x, y]
            #expect(results.compactMap { $0 }.count == 1)
            #expect(try await worker() == nil)
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 1)
            let later = FluentSessionAgenda(database: app.db, now: { hour + 1800 })
            #expect(try await later.callNext()?.ticket == second.ticket)
            let resumed = FluentCitizenRegister(database: app.db, now: { hour + 3600 })
            let next = HearCitizenMotion(docket: resumed) { _ in Desk() }
            #expect(try await next() == .published)
            let repeated = try await resumed.file(.appeal, publicationID: 1)
            #expect(repeated.ticket == pair[0].ticket)
            let reader = FluentPublishedDecreeReader(database: app.db)
            #expect(try await reader.publication(id: 1)?.content == Self.decree())
            let html = try await app.testing().sendRequest(.GET, "/decrees/1").body.string
            #expect(html.contains("Original ruling reversed"))
            #expect(html.contains("A queue requires two persons."))
            #expect(html.contains("A hat does not qualify as a second person."))
            #expect(!html.contains("<form") && !html.contains(pair[0].ticket.uuidString))
            let journal = try await FluentTreasury(database: app.db).journal(for: "consultation-42")
            #expect(journal.reservations.count == 2)
        }
    }

    @Test func clarificationCanPrecedeAnAppealWithIndependentReasons() async throws {
        try await withApp(configure: prepare) { app in
            let intake = FluentCitizenRegister(database: app.db, now: { hour })
            let client = try app.testing()
            var recorded: [CitizenMotion: Date] = [:]
            for motion in [CitizenMotion.clarification, .appeal] {
                let booking = try await intake.file(motion, publicationID: 1)
                let start = Sitting.start(of: booking.bookedFor)
                let agenda = FluentSessionAgenda(database: app.db, now: { start })
                #expect(try await agenda.callNext()?.ticket == booking.ticket)
                recorded[motion] = Date(timeIntervalSince1970: start + 300)
                let docket = FluentCitizenRegister(database: app.db, now: { start + 300 })
                let worker = HearCitizenMotion(docket: docket) { _ in Desk() }
                #expect(try await worker() == .published)
            }

            let html = try await client.sendRequest(.GET, "/decrees/1").body.string
            let first = try #require(html.range(of: #"id="clarification""#))
            let second = try #require(html.range(of: #"id="appeal""#))
            try #require(first.lowerBound < second.lowerBound)
            let clarification = html[first.upperBound..<second.lowerBound]
            let appeal = html[second.upperBound...]
            #expect(clarification.contains("Office of Further Clarification"))
            #expect(appeal.contains("Court of Administrative Appeals"))
            let firstDate = try #require(recorded[.clarification])
            let secondDate = try #require(recorded[.appeal])
            #expect(clarification.contains("<time datetime=\"\(firstDate.ISO8601Format())\">Recorded · "))
            #expect(appeal.contains("<time datetime=\"\(secondDate.ISO8601Format())\">Recorded · "))
            for (card, decision, heading, reason) in [
                (clarification, "A hat does not qualify as a second person.", "Reasons for the clarification",
                 "It is incapable of arriving independently."),
                (appeal, "The first person constitutes a queue.", "Reasons for the ruling",
                 "Requiring a second person would leave first place vacant.")
            ] {
                let parts = card.components(separatedBy: #"<details class="order-reasons">"#)
                try #require(parts.count == 2)
                #expect(parts[0].contains(decision) && !parts[0].contains(reason))
                let end = try #require(parts[1].range(of: "</details>"))
                let disclosure = parts[1][..<end.lowerBound]
                #expect(disclosure.contains("<summary>\(heading)</summary>"))
                #expect(disclosure.contains(reason))
            }
            #expect(!html.contains("<form"))
        }
    }

    @Test func registerUsesClosureTimeThenPendingSlotsThenAvailableMotions() {
        let now = Date(timeIntervalSince1970: hour)
        let slot = Sitting(at: hour).next.id
        func record(_ motion: CitizenMotion, _ booked: Int, closed: Date? = nil) -> CitizenProceeding {
            CitizenProceeding(motion: motion, bookedFor: booked, calledIn: nil, closedAt: closed, answer: nil)
        }
        func rows(_ records: [CitizenProceeding]) -> [ProceedingViewModel] {
            ProceedingViewModel.register(records, publicationID: 1, accepting: true, now: now)
        }

        let appeal = record(.appeal, slot, closed: now.addingTimeInterval(30))
        let clarification = record(.clarification, slot + 1, closed: now)
        #expect(rows([appeal, clarification]).map(\.id) == ["clarification", "appeal"])
        let tied = record(.clarification, slot + 1, closed: appeal.closedAt)
        #expect(rows([tied, appeal]).map(\.id) == ["appeal", "clarification"])

        let pending = record(.appeal, slot)
        let earlier = record(.clarification, slot - 1)
        #expect(rows([pending, earlier]).map(\.id) == ["clarification", "appeal"])
        #expect(rows([pending, clarification]).map(\.id) == ["clarification", "appeal"])
        let partial = rows([earlier])
        #expect(partial.first?.refresh == "/decrees/1#clarification")
        #expect(partial.last?.action == "/decrees/1/proceedings/appeal")
    }

    @Test func attemptsSurviveCrashesAndLateRepliesCannotReplaceTheOrder() async throws {
        try await withApp(configure: prepare) { app in
            let intake = FluentCitizenRegister(database: app.db, now: { hour })
            _ = try await intake.file(.clarification, publicationID: 1)
            _ = try await FluentSessionAgenda(database: app.db, now: { hour + 900 }).callNext()
            let docket = FluentCitizenRegister(database: app.db, now: { hour + 900 })
            let first = try #require(try await docket.next())
            #expect(try await docket.reserve(first))
            #expect(try await docket.next() == nil)
            for index in 2...3 {
                let time = hour + 900 + Double(index - 1) * 300
                let resumed = FluentCitizenRegister(database: app.db, now: { time })
                let worker = HearCitizenMotion(docket: resumed) { attempt in
                    #expect(attempt == index)
                    return Desk(failure: ConnectorError.invalidToolCall)
                }
                #expect(try await worker() == (index == 3 ? .unresolved : .deferred))
            }
            #expect(try await !docket.finish(first, answer: Desk().decide(first)))
            let record = try #require(try await intake.proceedings(for: 1).first)
            #expect(record.closedAt != nil && record.answer == nil)
            #expect(try await intake.next() == nil)
            let html = try await app.testing().sendRequest(.GET, "/decrees/1").body.string
            #expect(html.contains("Proceedings closed without an order."))
            #expect(!html.contains(#"class="order-reasons""#))
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 3)
        }
    }

    @Test func nonRecoverableProviderErrorsStopBeforeAnyFallback() async throws {
        let failures: [any Error] = [
            ConnectorError.gatewayStatus(401), ConnectorError.gatewayStatus(402), InvestigationError.modelBudgetExceeded
        ]
        for failure in failures {
            try await withApp(configure: prepare) { app in
                let intake = FluentCitizenRegister(database: app.db, now: { hour })
                _ = try await intake.file(.appeal, publicationID: 1)
                _ = try await FluentSessionAgenda(database: app.db, now: { hour + 900 }).callNext()
                let docket = FluentCitizenRegister(database: app.db, now: { hour + 900 })
                let worker = HearCitizenMotion(docket: docket) { _ in Desk(failure: failure) }
                #expect(try await worker() == .unresolved)
                let later = FluentCitizenRegister(database: app.db, now: { hour + 1200 })
                #expect(try await later.next() == nil)
                let record = try #require(try await later.proceedings(for: 1).first)
                #expect(record.closedAt != nil && record.answer == nil)
                #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 1)
            }
        }
    }

    @Test func expiredFinalLeaseClosesWithoutCallingAnotherModel() async throws {
        try await withApp(configure: prepare) { app in
            let intake = FluentCitizenRegister(database: app.db, now: { hour })
            _ = try await intake.file(.appeal, publicationID: 1)
            _ = try await FluentSessionAgenda(database: app.db, now: { hour + 900 }).callNext()
            for index in 0..<HearCitizenMotion.maximumAttempts {
                let time = hour + 900 + Double(index * 300)
                let docket = FluentCitizenRegister(database: app.db, now: { time })
                let brief = try #require(try await docket.next())
                #expect(try await docket.reserve(brief))
            }
            let resumed = FluentCitizenRegister(database: app.db, now: { hour + 1800 })
            let worker = HearCitizenMotion(docket: resumed) { _ in
                Issue.record("The exhausted filing may not start a fourth call.")
                return Desk()
            }
            #expect(try await worker() == .unresolved)
            #expect(try await worker() == nil)
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 3)
        }
    }

    @Test func dailyModeRetainsTheRecordButDoesNotAcceptNewFilings() async throws {
        try await withApp(configure: { app in
            try await configure(app, policy: ConsultationPolicy(schedule: .paris))
            try await app.autoMigrate()
        }) { app in
            let row = PublishedDecreeRecord()
            row.reference = "MUA-DEC-42"
            row.title = "The single person queue"
            row.content = try Self.decree()
            try await row.create(on: app.db)
            let prior = FluentCitizenRegister(database: app.db, now: { hour })
            _ = try await prior.file(.appeal, publicationID: 1)
            _ = try await FluentSessionAgenda(database: app.db, now: { hour + 900 }).callNext()
            let called = FluentCitizenRegister(database: app.db, now: { hour + 900 })
            let worker = HearCitizenMotion(docket: called) { _ in Desk() }
            #expect(try await worker() == .published)
            let client = try app.testing()
            let page = try await client.sendRequest(.GET, "/decrees/1")
            #expect(page.body.string.contains("Original ruling reversed"))
            #expect(!page.body.string.contains("<form"))
            let refused = try await client.sendRequest(.POST, "/decrees/1/proceedings/clarification",
                                                       headers: ["Sec-Fetch-Site": "same-origin"])
            #expect(refused.status == .notFound || refused.status == .methodNotAllowed)
            #expect(try await AppointmentRecord.query(on: app.db).count() == 1)
        }
    }

    @Test func wrongDispositionAndNonPublicTextCannotReachTheRegister() throws {
        for text in ["", "https://example.org", "<script>", "a\nb", String(repeating: "x", count: 641)] {
            let answer = CitizenAnswer(disposition: .affirmed, decision: text, reason: "The original text stands.")
            #expect(throws: InvestigationError.invalidPlan) { try answer.validate(for: .appeal) }
        }
        let reply = CitizenAnswer(disposition: .reversed, decision: "Reversed.", reason: "The hat was present.")
        #expect(throws: InvestigationError.invalidPlan) { try reply.validate(for: .clarification) }
    }
}

extension CitizenProceedingsTests {
    @Test func aCalledLegacyDecreeCannotBorrowFromTheNextSitting() async throws {
        try await withApp(configure: prepare) { app in
            let intake = FluentCitizenRegister(database: app.db, now: { hour })
            _ = try await intake.file(.appeal, publicationID: 1)
            let time = hour + 900
            _ = try await FluentSessionAgenda(database: app.db, now: { time }).callNext()
            let period = BudgetPeriod(Date(timeIntervalSince1970: time))
            var budget = ResearchBudget()
            try budget.start(period)
            budget.modelCallsToday = budget.availableCalls(in: period)
            let row = ResearchBudgetRecord()
            row.id = period.month
            row.ledger = budget
            try await row.create(on: app.db)
            let blocked = HearCitizenMotion(docket: FluentCitizenRegister(database: app.db, now: { time })) { _ in Desk() }
            #expect(try await blocked() == nil)
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 0)
            let resumed = HearCitizenMotion(docket: FluentCitizenRegister(database: app.db, now: { time + 900 })) {
                attempt in
                #expect(attempt == 1)
                return Desk()
            }
            #expect(try await resumed() == .published)
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 1)
        }
    }

    @Test(arguments: CitizenMotion.allCases)
    func freeConnectorReceivesOnlyTheRelevantRecordAndOnePermittedTool(_ motion: CitizenMotion) async throws {
        let gateway = try SpriteGateway(discovery: """
        {"match":"connected","connector":{"provider":"openrouter","gateway_base_url":"http://sprite.internal/v1/gateway/openrouter/test"}}
        """)
        let brief = CitizenBrief(ticket: UUID(), attempt: 1, motion: motion,
                                 title: "The single person queue", decree: try Self.decree(), sitting: Sitting(at: hour).id)
        let reply = try await Desk().decide(brief)
        let arguments = String(decoding: try JSONEncoder().encode(reply), as: UTF8.self)
        let transport = SpriteTransport { request, timeout in
            #expect(request.url == gateway.endpoint && timeout == .seconds(120))
            #expect(request.headers.first(name: "Authorization") == nil)
            var data = Data()
            for try await chunk in try #require(request.body) { data.append(contentsOf: chunk.readableBytesView) }
            let json = String(decoding: data, as: UTF8.self)
            #expect(json.contains(brief.decree.decision))
            #expect(!json.contains(brief.ticket.uuidString))
            let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let tools = try #require(body["tools"] as? [[String: Any]])
            #expect(tools.count == 1)
            let function = try #require(tools.first?["function"] as? [String: Any])
            #expect(function["name"] as? String == "issue_order")
            let schema = try #require(function["parameters"] as? [String: Any])
            let fields = try #require(schema["properties"] as? [String: [String: Any]])
            #expect(fields["decision"]?["maxLength"] as? Int == 640)
            #expect(fields["reason"]?["maxLength"] as? Int == 1_000)
            let choices = try #require(fields["disposition"]?["enum"] as? [String])
            let messages = try #require(body["messages"] as? [[String: String]])
            let system = try #require(messages.first?["content"])
            let payload = try #require(messages.last?["content"])
            let input = try JSONDecoder().decode([String: String].self, from: Data(payload.utf8))
            #expect(input["question"] == brief.title)
            #expect(input["decision"] == brief.decree.decision)
            #expect(input["reasons"] == brief.decree.reason)
            switch motion {
            case .appeal:
                #expect(choices == ["affirmed", "varied", "reversed"])
                #expect(Set(input.keys) == ["question", "decision", "reasons"])
                #expect(system.contains("Sit as the Court of Administrative Appeals."))
                #expect(system.contains("fresh objection") && system.contains("unexpected consequence"))
                #expect(system.contains("Affirm if the objection fails"))
                #expect(system.contains("Even an affirmation must settle something new"))
            case .clarification:
                #expect(choices == ["clarified"])
                #expect(system.contains("Sit as the Office of Further Clarification."))
                #expect(input["reply"] == brief.decree.reply)
                #expect(input["motion"] == brief.decree.debate?.thesis)
                #expect(input["opposition"] == brief.decree.debate?.antithesis)
                #expect(system.contains("without changing it") && !system.contains("fresh objection"))
            }
            let call: [String: Any] = ["type": "function", "function": ["name": "issue_order", "arguments": arguments]]
            let choice: [String: Any] = ["finish_reason": "tool_calls", "message": ["tool_calls": [call]]]
            return (200, try JSONSerialization.data(withJSONObject: [
                "choices": [choice], "usage": ["cost": 0, "total_tokens": 500]
            ] as [String: Any]))
        }
        #expect(throws: ConnectorError.freeModelRequired) {
            try OpenRouterCitizenDesk(model: "paid/model", gateway: gateway, transport: transport)
        }
        let desk = try OpenRouterCitizenDesk(model: "test/model:free", gateway: gateway, transport: transport)
        #expect(try await desk.decide(brief) == reply)
    }
}
