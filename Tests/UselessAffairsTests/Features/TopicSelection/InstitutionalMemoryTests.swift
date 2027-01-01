import Fluent
import FluentSQLiteDriver
import Foundation
import Testing
import VaporTesting
@testable import UselessAffairs

struct InstitutionalMemoryTests {
    private func seed(_ slate: [Topic], day: Int, opened: Bool = true, on db: any Database) async throws {
        let record = TopicRecord()
        record.id = day
        record.slate = slate
        record.edition = TopicEdition(day: day)
        record.busyUntil = 0
        try await record.create(on: db)
        guard opened else { return }
        let row = ConsultationRecord()
        row.id = day
        let options = slate.enumerated().map { BallotOption(id: $0, question: $1.question) }
        row.poll = try Consultation(day: day, options: options, now: 0, duration: 0)
        row.signingKey = Data()
        try await row.create(on: db)
    }

    @Test func filterRetainsEveryPossibleReferenceAcrossCommonWordProportions() {
        let words = ["may", "the", "be", "on", "bell", "queue", "lamp", "recess", "must", "chair"]
        // Vary how many common words can cover a near copy, including the
        // exact threshold and cases with no shared substantive word.
        for length in 1...words.count {
            let topic = Topic(ballotQuestion: words.prefix(length).joined(separator: " ") + "?")
            let fingerprint = TopicFingerprint(topic)
            let veto = fingerprint.probe(forReview: false)
            let reader = fingerprint.probe(forReview: true)
            for mask in 1..<(1 << length) {
                let subset = words.prefix(length).enumerated().compactMap { index, word in
                    mask & (1 << index) == 0 ? nil : word
                }
                let old = Topic(ballotQuestion: subset.joined(separator: " ") + "?")
                let previous = ArchivedTopic(day: 1, topic: old)
                let matches = EditorialMatches(for: topic, in: [previous])
                let terms = TopicFingerprint(old).terms
                if matches.nearCopy != nil {
                    #expect(terms.compactMap { veto.weights[$0] }.reduce(0, +) >= veto.required)
                }
                if !matches.references.isEmpty {
                    #expect(terms.compactMap { reader.weights[$0] }.reduce(0, +) >= reader.required)
                }
            }
        }
    }

    @Test func commonWordsAloneCannotQualifyAsALooseReference() {
        let question = Topic(ballotQuestion: "May the bell be on?")
        let probe = TopicFingerprint(question).probe(forReview: true)
        #expect(probe.required == 4)
        #expect(probe.weights.count == 5)
    }

    @Test func migrationAndRebuildMatchExhaustiveSearchAcrossCalendarAndSessionIDs() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let index = CreateTopicIndex()
            try await index.revert(on: app.db)
            let oldest = [
                Topic(ballotQuestion: "May the bell be on?"),
                Topic(ballotQuestion: "Does an idle escalator require a separate licence today?"),
                Topic(ballotQuestion: "Should a café door employ a full-time attendant?")
            ]
            try await seed(oldest, day: 1, on: app.db)
            var history = oldest.map { ArchivedTopic(day: 1, topic: $0) }
            for day in 2...67 {
                let slate = ["north", "east", "west"].map {
                    Topic(ballotQuestion: "May umbrella \(day) face \($0) during recess?")
                }
                try await seed(slate, day: day, on: app.db)
                history.insert(contentsOf: slate.map { ArchivedTopic(day: day, topic: $0) }, at: 0)
            }
            let cutoff = Sitting.firstEdition(on: 97) + 1
            let provisional = Topic(ballotQuestion: "Must every kettle sing in tune?")
            try await seed([provisional], day: 68, opened: false, on: app.db)
            try await seed([provisional], day: cutoff, on: app.db)
            let candidates = [
                "May the bell be?", // Four of five words, only one substantive.
                "Did an idle escalator require a separate licence today?",
                "SHOULD a cafe DOOR employ a full time attendant?",
                "May umbrella 67 face south during recess?",
                "Can an umbrella require recess?",
                "Must every kettle sing in tune?",
                "May the the bell be on?",
                "May an umbrella vote?"
            ].map { Topic(ballotQuestion: $0) }
            let store = FluentTopicStore(database: app.db)
            for pass in 0...1 {
                if pass == 1 { try await index.revert(on: app.db) }
                try await index.prepare(on: app.db)
                #expect(try await store.latestPrecedent(before: cutoff) == 67)
                #expect(try await store.recentHistory(before: cutoff).map(\.day) == [67, 67, 67])
                let indexed = try await store.matches(for: candidates, before: cutoff)
                try #require(indexed.count == candidates.count)
                #expect(indexed[0].nearCopy?.day == 1)
                #expect(indexed[4].references.map(\.question) == history.prefix(2).map(\.topic.question))
                #expect(indexed[5].references.isEmpty)
                let conflicts = try await store.conflicts(for: candidates, before: cutoff)
                for (candidate, actual) in zip(candidates, indexed) {
                    let expected = EditorialMatches(for: candidate, in: history)
                    #expect(actual.references == expected.references)
                    #expect(actual.nearCopy == expected.nearCopy)
                    let blocked = history.contains { candidate.conflicts(with: $0.topic) }
                    #expect(conflicts.contains { candidate.conflicts(with: $0.topic) } == blocked)
                }
            }
        }
    }

    @Test func recallAndRevisionMaySkipOnlyTheirOwnPrecedent() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let original = FoundingCommission.catalogue[1]
            let variation = Topic(ballotQuestion: "Does a person waiting alone constitute a queue today?")
            let index = CreateTopicIndex()
            try await index.revert(on: app.db)
            try await seed([original], day: 1, on: app.db)
            try await seed([original, variation], day: 4, on: app.db)
            try await index.prepare(on: app.db)
            let store = FluentTopicStore(database: app.db)
            let origin = ArchivedTopic(day: 4, topic: original)
            let matches = try await store.matches(for: [original], before: 5, excluding: origin)
            #expect(matches[0].references.map(\.day) == [1, 4])
            #expect(matches[0].references.last?.question == variation.question)
            let conflicts = try await store.conflicts(for: [original], before: 5)
            #expect(conflicts.map(\.day) == [4, 1])
            let single = try await store.matches(for: [original], before: 4, excluding: .init(day: 1, topic: original))
            #expect(single[0].references.isEmpty)
        }
    }

    @Test func legacyConflictsNeedNoSharedWordsAndDoNotBecomeReaderReferences() async throws {
        try await withApp(configure: configure) { app in
            try await app.autoMigrate()
            let index = CreateTopicIndex()
            try await index.revert(on: app.db)
            let old = Topic(question: "Are postal stamps allowed to retire?", subject: "Café", domain: "a",
                            method: "b", angle: "c", query: "retired stamps")
            try await seed([old], day: 1, on: app.db)
            try await index.prepare(on: app.db)
            let store = FluentTopicStore(database: app.db)
            for (subject, query) in [("CAFE", "lamps"), ("lamps", "RETIRED-STAMPS")] {
                let topic = Topic(question: "Must lamps sleep?", subject: subject, domain: "d",
                                  method: "e", angle: "f", query: query)
                #expect(try await store.conflicts(for: [topic], before: 200).map(\.topic) == [old])
                #expect(try await store.matches(for: [topic], before: 200)[0].references.isEmpty)
            }
        }
    }
}
