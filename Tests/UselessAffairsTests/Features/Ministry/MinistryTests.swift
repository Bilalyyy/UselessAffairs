import Fluent
import Foundation
import Testing
import VaporTesting
@testable import UselessAffairs

struct MinistryTests {
    private func prepare(_ app: Application) async throws {
        try await configure(app)
        try await app.autoMigrate()
    }

    @Test func allSectionsShareOneAccessibleMenuIncludingArchivedBallots() async throws {
        try await withApp(configure: prepare) { app in
            let record = ConsultationRecord()
            record.id = 42
            record.poll = try Consultation(
                day: 42, options: [.init(id: 1, question: "A matter of record?")], now: 0, duration: 0
            )
            record.signingKey = Data(repeating: 0, count: 32)
            try await record.create(on: app.db)
            let client = try app.testing()
            let paths = ["/", "/consultations", "/decrees", "/treasury"]
            for path in paths + ["/consultations/42"] {
                let response = try await client.sendRequest(.GET, path)
                #expect(response.status == .ok)
                let html = response.body.string
                let active = path == "/consultations/42" ? "/consultations" : path
                let policy = try #require(response.headers.first(name: "Content-Security-Policy"))
                let directives = Set(policy.components(separatedBy: "; "))
                #expect(directives.contains("default-src 'none'"))
                #expect(directives.contains("frame-ancestors 'none'"))
                #expect(directives.contains("script-src 'self'"))
                let allowsForms = active == "/consultations" || active == "/decrees"
                #expect(directives.contains(allowsForms ? "form-action 'self'" : "form-action 'none'"))
                #expect(directives.contains("img-src 'self'") == (active == "/"))
                #expect(html.contains("href=\"#main\""))
                #expect(html.contains("aria-controls=\"primary\""))
                #expect(html.contains("aria-expanded=\"false\""))
                #expect(html.contains("src=\"/assets/shared/navigation.js\""))
                #expect(html.contains("href=\"/legal\">Legal &amp; Privacy</a>"))
                #expect(html.components(separatedBy: "id=\"cookie-notice\"").count == 2)
                #expect(html.contains(#"href="https://www.linkedin.com/company/147177580" rel="me noreferrer">LinkedIn</a>"#))
                let start = try #require(html.range(of: "<nav id=\"primary\""))
                let end = try #require(html[start.upperBound...].range(of: "</nav>"))
                let menu = String(html[start.upperBound..<end.lowerBound])
                #expect(menu.components(separatedBy: "aria-current=").count == 2)
                #expect(menu.contains("href=\"\(active)\" aria-current=\"page\""))
                for link in paths { #expect(menu.contains("href=\"\(link)\"")) }
            }
        }
    }

    @Test func sharedLinksKeepTheirDestinationAfterTheHomepageMove() async throws {
        try await withApp(configure: prepare) { app in
            let client = try app.testing()
            for (old, new) in [
                ("/ministry", "/"),
                ("/?through=7", "/decrees?through=7"),
                ("/?page=2&through=18", "/decrees?page=2&through=18"),
                ("/?page=3&next=https://example.org", "/decrees?page=3")
            ] {
                let response = try await client.sendRequest(.GET, old)
                #expect(response.status == .movedPermanently)
                #expect(response.headers.first(name: "Location") == new)
            }
            let home = try await client.sendRequest(.GET, "/?ref=announcement")
            #expect(home.status == .ok)
            #expect(home.body.string.contains("<h1>The Ministry</h1>"))
        }
    }

    @Test func mismatchedReferenceCannotLinkAnUnrelatedCase() async throws {
        try await withApp(configure: prepare) { app in
            let record = PublishedDecreeRecord()
            record.reference = "MUA-DEC-43"
            record.title = "An inconsistent entry"
            let snapshot = """
            {"day":42,"issuedAt":0,"outcome":"withheld","decision":"Withheld","reason":"Insufficient evidence","sources":[]}
            """
            record.content = try JSONDecoder().decode(Decree.self, from: Data(snapshot.utf8))
            try await record.create(on: app.db)

            let client = try app.testing()
            let response = try await client.sendRequest(.GET, "/")
            let html = response.body.string
            #expect(response.status == .ok)
            #expect(html.contains("Standing orders"))
            #expect(!html.contains(record.title))
            #expect(!html.contains("/consultations/42"))
            let register = try await client.sendRequest(.GET, "/decrees")
            #expect(register.body.string.contains(record.title))
            #expect(!register.body.string.contains("/consultations/42"))
            let detail = try await client.sendRequest(.GET, "/decrees/1")
            #expect(detail.status == .ok)
            #expect(detail.body.string.contains(record.title))
            #expect(!detail.body.string.contains("/consultations/42"))
            #expect(!detail.body.string.contains("Insufficient evidence"))
        }
    }

    @Test func directoryExplainsTheOfficesWithoutOpeningACase() async throws {
        try await withApp(configure: prepare) { app in
            let client = try app.testing()
            let response = try await client.sendRequest(.GET, "/")
            let html = response.body.string
            #expect(response.status == .ok)
            #expect(response.headers.first(name: "Set-Cookie") == nil)
            #expect(html.contains("href=\"/consultations\">Public consultations"))
            #expect(html.contains("href=\"/decrees\">Register of Decrees"))
            #expect(html.contains("Standing orders"))
            #expect(html.contains("Research allowance per case</dt><dd>M$ 62,500</dd>"))
            #expect(html.contains("seeking out, investigating and formally settling matters of no practical consequence"))
            #expect(html.contains("appeal a decree or request clarification"))
            #expect(html.contains("All subsequent decisions are entrusted to the Ministry’s autonomous agent."))
            #expect(html.contains("In the absence of human participation, proceedings shall continue as usual."))
            #expect(!html.contains("expenditure-note"))
            #expect(!html.contains("Search limit per case"))
            #expect(!html.contains("Latest case"))
            #expect(!html.contains("Watch the parliamentary debate"))
            #expect(!html.contains("Annual return on the deterioration"))
            #expect(html.contains("Office of Institutional Deterioration"))
            #expect(!html.contains("<form"))
            #expect(html.contains("fictional institution"))
            for term in ["Minister of Useless Affairs", "Deputy Minister", "The Citizens", "OpenRouter",
                         "Tavily", "Fly Sprites", "SQLite", "Vapor", "National Archives", "GitHub Actions",
                         "Daily cycle · Fly Automations", "Topic selection · Swift", "Investigations · Swift",
                         "Founding Commission", "Office of Rejected Affairs Appeals", "National Reserve of Unresolved Affairs",
                         "Directorate of Investigations", "The House of Useless Affairs", "Parliamentary proceedings · Swift",
                         "Public Gallery", "Three.js · TypeScript", "Decrees", "Treasury",
                         "Court of Administrative Appeals", "Office of Further Clarification",
                         "Office of Ministerial Consistency", "Office of Public Communications", "Buffer", "LinkedIn"] {
                #expect(html.contains(term), "Missing directory entry for \(term)")
            }
            let directory = MinistryDirectory()
            #expect(directory.procedure.contains { $0.title == "The House of Useless Affairs" })
            #expect(directory.services.contains { $0.title == "Public Gallery" })
            #expect(html.contains("The Minister is under no obligation to have listened."))
            #expect(html.contains("Permits citizens to witness parliamentary proceedings in three dimensions."))
            #expect(html.contains("Attendance is optional. Understanding is neither required nor guaranteed."))
            let offices = directory.appointments + directory.procedure + directory.services
            let entries = html.components(separatedBy: "<details class=\"office\">").dropFirst()
            #expect(entries.count == offices.count)
            for (office, entry) in zip(offices, entries) {
                let end = try #require(entry.range(of: "</details>"))
                let details = String(entry[..<end.lowerBound])
                #expect(details.contains("<summary>\(office.title)</summary>"))
                if office.title == "The Citizens" {
                    #expect(details.contains("Homo sapiens · Optional external dependency"))
                    #expect(!details.contains("<a "))
                    continue
                }
                let href = try #require(office.designation.href)
                #expect(details.components(separatedBy: "<a ").count == 2)
                #expect(details.contains("href=\"\(href)\""))
                #expect(details.contains(#"target="_blank" rel="noopener noreferrer""#))
                #expect(details.contains(">\(office.designation.label)</a>"))
                if let filename = office.designation.filename {
                    #expect(details.contains("title=\"GitHub · \(filename)\""))
                }
            }
            let post = try await client.sendRequest(.POST, "/")
            #expect(post.status == .notFound || post.status == .methodNotAllowed)
            #expect(try await InvestigationRecord.query(on: app.db).count() == 0)
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 0)
            #expect(try await TopicRecord.query(on: app.db).count() == 0)
        }
    }

    @Test func directoryReferencesPointToPublicPagesAndExistingSourceFiles() throws {
        let directory = MinistryDirectory()
        let source = "https://github.com/Bilalyyy/UselessAffairs/blob/main/"
        for office in directory.appointments + directory.procedure + directory.services {
            let link = office.designation
            guard let href = link.href else { continue }
            let url = try #require(URL(string: href))
            if href.hasPrefix(source) {
                let path = String(href.dropFirst(source.count))
                #expect(FileManager.default.fileExists(atPath: path), "Missing source for \(office.title)")
                #expect(link.filename == url.lastPathComponent)
                #expect(link.label.hasSuffix(" · Swift") == path.hasSuffix(".swift"))
                #expect(!link.label.contains(url.lastPathComponent))
            } else {
                #expect(url.scheme == "https")
                #expect(link.filename == nil)
            }
        }
        let investigations = try #require(directory.procedure.first { $0.title == "Directorate of Investigations" })
        #expect(investigations.designation.href == source + "Sources/UselessAffairs/Features/Investigations/Application/RunInvestigation.swift")
        let research = try #require(directory.services.first { $0.title == "Bureau of Documentary Research" })
        #expect(research.designation.href == "https://fly.io/sprites/ecosystem/#connectors/tavily")
        let gallery = try #require(directory.services.first { $0.title == "Public Gallery" })
        #expect(gallery.designation.href == "https://threejs.org/")
    }

    @Test func retainedOriginalIsChargedOnceInTreasuryWithoutAnAnnualReturnOnTheHomepage() async throws {
        try await withApp(configure: prepare) { app in
            let timestamp = Date().timeIntervalSince1970
            let today = Int(timestamp / 86_400)
            let topic = Topic(question: "Should a private draft be sealed?", subject: "envelopes", domain: "mail",
                              method: "survey", angle: "confidentiality", query: "private search terms",
                              debate: Debate(thesis: "The envelope demands it.", antithesis: "The stamp objects."))
            let review = TopicReview(id: 2, safe: true, duplicate: false, scores: [20, 12, 16, 14, 9, 9],
                                     reason: "Private editorial notes")
            let entry = NationalReserve.Entry(day: today - 1, id: 2, topic: topic, screening: .unsearched,
                                              support: 0, review: review)
            let row = RefinementRecord()
            row.id = today
            row.origin = entry.day
            row.candidate = entry.id
            row.stage = .retained
            row.job = try #require(ReserveRefinement(entry))
            try await row.create(on: app.db)
            try await updateBudget(on: app.db, timestamp: timestamp, .refinement(day: today))
            let client = try app.testing()
            let home = try await client.sendRequest(.GET, "/").body.string
            #expect(home.contains("Office of Institutional Deterioration"))
            #expect(!home.contains("Annual return") && !home.contains("Originals upheld"))
            let html = try await client.sendRequest(.GET, "/treasury").body.string
            #expect(html.contains("Institutional deterioration<small>1 × M$ 1,000</small>"))
            #expect(html.contains("Ministerial deliberation<small>0 × M$ 1,000</small>"))
            #expect(html.contains("Expenditure on institutional deterioration remains payable even where the original matter is found to be sufficiently useless."))
            for page in [home, html] {
                #expect(!page.contains(topic.question) && !page.contains(topic.query))
            }
            #expect(try await RefinementRecord.find(today, on: app.db)?.stage == .retained)
            #expect(try await TreasuryEntryRecord.query(on: app.db).count() == 1)
        }
    }

    @Test func onlyClosedBallotsSupplyFigures() async throws {
        try await withApp(configure: prepare) { app in
            let record = ConsultationRecord()
            record.id = 42
            record.poll = try Consultation(
                day: 42, options: [.init(id: 1, question: "A?"), .init(id: 2, question: "B?"),
                                   .init(id: 3, question: "C?")],
                now: 100, duration: 60
            )
            record.signingKey = Data(repeating: 0, count: 32)
            try await record.create(on: app.db)
            let reader = FluentClosedBallotReader(database: app.db)
            #expect(try await reader.result(day: 42, at: Date(timeIntervalSince1970: 159)) == nil)
            let result = try await reader.result(day: 42, at: Date(timeIntervalSince1970: 160))
            #expect(result?.accepted == 0)
            #expect(result?.matters == 3)
        }
    }

    private func summary(_ expenditure: CaseExpenditure) -> MinistryViewModel {
        MinistryViewModel(MinistryCase(publicationID: 1, day: 42, question: "A?", ballot: nil,
                                       sources: 1, outcome: .ruling, commitments: expenditure))
    }

    @Test func civicChargesAloneDoNotImplyFreeResearch() {
        var spending = CaseExpenditure()
        spending.add(500, for: .opening)
        let model = summary(spending)
        #expect(model.figures.map(\.label) == ["Sources cited", "Total expenditure"])
        #expect(model.figures.last?.value == "M$ 500")
        #expect(model.expenditureNote == "Includes M$ 500 in electoral expenses.")
    }

    @Test func latestCaseUsesPostedAmountsAndOnlyItemizesRecordedCharges() {
        var spending = CaseExpenditure()
        spending.add(875, for: .deliberation, to: .selection)
        spending.add(1_000, for: .deliberation, to: .investigation)
        spending.add(2_345, for: .search, to: .investigation)
        let historical = summary(spending)
        #expect(historical.figures.map(\.value) == ["1", "M$ 1,875", "M$ 2,345", "M$ 4,220"])
        #expect(historical.expenditureNote == nil)

        spending.add(225, for: .publication)
        let direct = summary(spending)
        #expect(direct.figures.last?.value == "M$ 4,445")
        #expect(direct.expenditureNote == "Includes M$ 225 in publication costs.")
    }

    @Test func parliamentaryChargesAreItemizedOutsideMinisterialDeliberations() {
        var spending = CaseExpenditure()
        spending.add(1_000, for: .deliberation, to: .investigation)
        spending.add(500, for: .opening)
        spending.add(250, for: .publication)
        #expect(DecreeViewModel.Statement(spending).parliament == nil)
        spending.add(800, for: .deliberation, to: .parliament)
        let model = summary(spending)
        #expect(model.figures.map(\.value) == ["1", "M$ 1,000", "M$ 0", "M$ 2,550"])
        #expect(model.expenditureNote?.contains("M$ 800 for parliamentary proceedings") == true)
        let statement = DecreeViewModel.Statement(spending)
        #expect(statement.parliament == "M$ 800")
        #expect(statement.investigation == "M$ 1,000")
        #expect(statement.total == "M$ 2,550")
    }

    @Test func olderWithheldDecisionHasNoInventedJournalOrBallot() {
        let file = MinistryCase(publicationID: 1, day: 42, question: "A?", ballot: nil, sources: 2,
                                outcome: .withheld, commitments: nil)
        let model = MinistryViewModel(file)
        #expect(model.reportLink == nil)
        #expect(model.expenditureNote == nil)
        #expect(model.figures.map(\.label) == ["Sources examined"])
        #expect(model.figures.map(\.value) == ["2"])
    }
}
