import Foundation
import Testing
@testable import UselessAffairs

struct AppealsOfficeTests {
    private func topic(_ name: String, subject: String? = nil, query: String? = nil) -> Topic {
        Topic(question: "Should \(name) receive diplomatic immunity?", subject: subject ?? name,
              domain: name, method: "survey", angle: "immunity", query: query ?? "history of \(name)")
    }

    private func review(_ id: Int, safe: Bool = true, duplicate: Bool = false,
                        scores: [Int] = [20, 15, 15, 10, 10, 10]) -> TopicReview {
        TopicReview(id: id, safe: safe, duplicate: duplicate, scores: scores, reason: "Reviewed")
    }

    private func result(day: Int, score: Int) throws -> (Consultation, TopicEdition) {
        var edition = TopicEdition(day: day)
        edition.topics = ["clock", "spoon", "hat"].map { topic("\($0)\(day)") }
        edition.shortlist = [0, 1, 2]
        let options = edition.topics.enumerated().map { BallotOption(id: $0.offset, question: $0.element.question) }
        for id in edition.topics.indices {
            edition.scores[id] = score
            edition.reviews.append(review(id))
            edition.checks[id] = SearchEvidence(retrievedAt: Date(timeIntervalSince1970: 0), sources: [
                SearchSource(url: "https://example.org/fact", excerpt: "Documentary lead")
            ])
            edition.decisions.append(.init(id: id, source: 1, reason: "Verified"))
        }
        return (try Consultation(day: day, options: options, now: 0, duration: 60), edition)
    }

    @Test func onlyTwentyBestDistinctRunnersUpSurviveIncludingUncontestedReturns() throws {
        let previous = try (1...12).map { try result(day: $0, score: 90 - $0) }
        var reserve = NationalReserve(previous, at: 60)
        #expect(reserve.entries.count == 20)
        #expect(reserve.entries.allSatisfy { $0.id != 0 && $0.support == 0 })
        let latest = try result(day: 13, score: 100)
        reserve = NationalReserve(previous + [latest, latest], at: 60)
        #expect(reserve.entries.count == 20)
        #expect(reserve.entries.prefix(2).map(\.day) == [13, 12])
        #expect(reserve.entries.count { $0.day == 13 } == 2)
        #expect(reserve.entries.last?.day == 7)
        #expect(reserve.available(on: 20).first?.day == 13)
        #expect(reserve.available(on: 44).isEmpty)
    }

    @Test func recentSessionsCannotCrowdEveryEligibleMatterOutOfTheReserve() throws {
        let today = Sitting.firstEdition(on: 20_000)
        let eligible = try result(day: today - 3 * Sitting.perDay, score: 80)
        let recent = try (1...24).map { try result(day: today - $0, score: 80) }
        let archive = NationalReserve(recent + [eligible], at: 60, forEdition: today)
        #expect(archive.entries.count == NationalReserve.capacity)
        #expect(archive.available(on: today).count == 2)
    }

    @Test func voteShareOutranksRawVotesAndArchiveMarks() throws {
        var (older, first) = try result(day: 1, score: 55)
        var (newer, second) = try result(day: 2, score: 99)
        older.counts = [0: 6, 2: 4]
        newer.counts = [0: 15, 1: 5]
        let reserve = NationalReserve([(newer, second), (older, first)], at: 60)
        #expect(reserve.entries.map(\.day) == [1, 2, 1, 2])
        #expect(reserve.entries.map(\.id) == [2, 1, 1, 2])
    }

    @Test func recallsPromoteTheNextBestRunnersUpRegardlessOfReadOrder() throws {
        let previous = try (1...11).map { try result(day: $0, score: 90 - $0) }
        let reserve = NationalReserve(previous, at: 60)
        #expect(reserve.entries.last?.day == 3)
        // One verified newcomer leaves exactly two vacancies for the reserve.
        var (_, next) = try result(day: 12, score: 95)
        next.shortlist = nil
        next.decisions = next.decisions.filter { $0.id == 0 }
        AppealsOffice(policy: .init(day: 12, history: [])).complete(&next, from: reserve)
        #expect(next.admissions?.count == 2)
        let options = try #require(next.shortlist).map {
            BallotOption(id: $0, question: next.topics[$0].question, admission: next.admissions?[$0]?.route)
        }
        let open = try Consultation(day: 12, options: options, now: 100, duration: 60)
        for records in [previous + [(open, next)], [(open, next)] + previous] {
            let updated = NationalReserve(records, at: 110)
            #expect(updated.entries.count == 20)
            #expect(updated.entries.first?.day == 11)
            #expect(updated.entries.last?.day == 1)
        }
    }

    @Test func recalledLoserLeavesImmediatelyAndCannotStandAThirdTime() throws {
        let (poll, edition) = try result(day: 1, score: 80)
        let records = [(poll, edition)]
        #expect(NationalReserve(records, at: 59).entries.isEmpty)
        let reserve = NationalReserve(records, at: 60)
        var next = TopicEdition(day: 8)
        next.topics = [topic("newcomer")]
        next.reviews = [review(0)]
        let history = edition.slate.map { ArchivedTopic(day: 1, topic: $0) }
        AppealsOffice(policy: .init(day: 8, history: history)).complete(&next, from: reserve)
        let ids = try #require(next.shortlist)
        #expect(ids == [1, 2, 0])
        let options = ids.map { BallotOption(id: $0, question: next.topics[$0].question,
                                             admission: next.admissions?[$0]?.route) }
        var second = try Consultation(day: 8, options: options, now: 100, duration: 60)
        _ = try second.cast(0, duplicate: false, at: 101)
        let register = records + [(second, next)]
        #expect(NationalReserve(register, at: 110).entries.isEmpty)
        #expect(NationalReserve(register, at: 160).entries.isEmpty)
        // Quarantining the second private edition cannot restore its two recalls.
        #expect(NationalReserve(records, at: 160, ballots: [poll, second]).entries.isEmpty)
        var opening = try BallotOpening(next)
        try opening.check(poll)
        #expect(try opening.validatedOptions() == options)
        // A differently worded recall still consumes the same candidacy.
        let earlier = try Consultation(day: 7, options: [
            BallotOption(id: 0, question: "May a scarf claim a winter allowance?", admission: options[0].admission)
        ], now: 90, duration: 0)
        #expect(throws: ConsultationError.invalidSlate) {
            try opening.check(earlier)
        }
    }

    @Test func appealMayRelaxOverallMeritButNeverSafetyOriginalityOrUselessness() {
        var edition = TopicEdition(day: 8)
        edition.topics = ["unsafe", "copied", "useful", "unrated", "weak", "sound", "previous"].map { topic($0) }
        edition.reviews = [
            review(0, safe: false), review(1, duplicate: true), review(2, scores: [12, 20, 20, 15, 10, 10]),
            review(3, scores: []), review(4, scores: [15, 10, 10, 5, 2, 2]),
            review(5, scores: [15, 10, 10, 5, 3, 2]), review(6)
        ]
        let policy = EditorialPolicy(day: 8, history: [.init(day: 1, topic: edition.topics[6])])
        AppealsOffice(policy: policy).complete(&edition, from: NationalReserve())
        #expect(edition.shortlist == [5])
        #expect(edition.admissions?[5]?.route == .appeal)
        #expect(edition.searchesUsed == 0)
    }

    @Test func appealLooksPastAHigherRankedMatterThatWouldBlockTwoSeats() {
        var edition = TopicEdition(day: 1)
        edition.topics = [topic("anchor"), topic("bells", subject: "bronze", query: "ringing sounds"),
                          topic("coins", subject: "bronze"), topic("phones", query: "ringing sounds")]
        edition.reviews = edition.topics.indices.map { review($0) }
        AppealsOffice(policy: .init(day: 1, history: [])).complete(&edition, from: NationalReserve())
        #expect(edition.shortlist == [0, 2, 3])
    }

    @Test func onlyTheClosedInauguralShortBallotCanDeferUnheardAppeals() throws {
        let json = #"""
        {"day":10,"opens":0,"closes":60,"options":[{"id":4,"question":"Original A?"},{"id":5,"question":"Original B?"}],
         "counts":{},"flagged":{},"duplicates":0,"invalid":0,"recent":{}}
        """#
        let poll = try JSONDecoder().decode(Consultation.self, from: Data(json.utf8))
        var first = TopicEdition(day: 10)
        first.topics = (0..<8).map { topic("proposal\($0)") }
        first.shortlist = [4, 5]
        first.reviews = first.topics.indices.map { review($0) }
        first.decisions = [0, 1, 2].map { EvidenceReview(id: $0, source: 0, reason: "Inconclusive") }
        let register = [(poll, first)]
        #expect(NationalReserve(register, at: 59, firstDay: 10).inauguralEdition == nil)
        #expect(NationalReserve(register, at: 60, firstDay: 9).inauguralEdition == nil)
        let reserve = NationalReserve(register, at: 60, firstDay: 10)
        var mixed = TopicEdition(day: 11)
        mixed.topics = [topic("arrival"), topic("departure"), topic("unsafe")]
        mixed.reviews = [
            review(0, scores: [15, 10, 10, 5, 3, 2]),
            review(1, scores: [15, 10, 10, 5, 3, 3]),
            review(2, safe: false)
        ]
        AppealsOffice(policy: .init(day: 11, history: [])).complete(&mixed, from: reserve)
        #expect(mixed.shortlist == [1, 0, 3])
        #expect(mixed.admissions?[3]?.inauguralReview != nil)
        // The first pair of compatible motions needs an inaugural substitute,
        // but a different combination fills all three seats without one.
        var current = TopicEdition(day: 11)
        current.topics = [topic("anchor"), topic("bells", subject: "bronze", query: "ringing sounds"),
                          topic("coins", subject: "bronze"), topic("phones", query: "ringing sounds")]
        current.reviews = current.topics.indices.map { review($0) }
        AppealsOffice(policy: .init(day: 11, history: [])).complete(&current, from: reserve)
        #expect(current.shortlist == [0, 2, 3])
        var history: [ArchivedTopic] = []
        for day in 11...12 {
            var next = TopicEdition(day: day)
            AppealsOffice(policy: .init(day: day, history: history)).complete(&next, from: reserve)
            #expect(next.slate.count == 3)
            #expect(next.searchesUsed == 0)
            for id in try #require(next.shortlist) {
                let admission = try #require(next.admissions?[id])
                #expect(admission.route == .appeal)
                let original = try #require(admission.inauguralReview)
                #expect(first.topics[original.id] == next.topics[id])
                switch (original.id, admission.screening) {
                case (0...2, .inconclusive), (3, .unsearched), (6...7, .unsearched): break
                default: Issue.record("Unexpected prior screening or ballot option")
                }
            }
            history += next.slate.map { ArchivedTopic(day: day, topic: $0) }
        }
        #expect(Set(history.map(\.topic.subject)).count == 6)
        var later = TopicEdition(day: 13)
        AppealsOffice(policy: .init(day: 13, history: history)).complete(&later, from: reserve)
        #expect(later.slate.isEmpty)
        var expired = TopicEdition(day: 41)
        AppealsOffice(policy: .init(day: 41, history: [])).complete(&expired, from: reserve)
        #expect(expired.slate.isEmpty)

        let ordinary = try result(day: 1, score: 78)
        #expect(NationalReserve([ordinary], at: 60, firstDay: 1).inauguralEdition == nil)
    }

    @Test func reconsiderationNeedsAnAdoptedNewDisputeAndStillObservesTheWaitingPeriod() throws {
        let (poll, original) = try result(day: 10, score: 71)
        var edition = original
        let marks = [4, 2, 1, 1, 8, 8, 3]
        edition.reviews[0] = review(0, scores: marks)
        edition.topics[0].debate = Debate(thesis: "Time crosses borders.", antithesis: "A clock stays home.")
        let motion = edition.topics[0]
        func reserve(_ jobs: [AdmissionRoute: NationalReserve.Refinement] = [:]) -> NationalReserve {
            NationalReserve([(poll, edition)], at: 70, openDebates: [10: motion.question], refinements: jobs)
        }
        let entry = try #require(reserve().entries.first { $0.id == 0 })
        #expect(!reserve().available(on: 13).contains { $0.id == 0 })
        var job = try #require(ReserveRefinement(entry))
        #expect(job.feedback == "Reviewed")
        #expect(job.isReconsideration)
        #expect(!reserve([job.reference: .unchanged]).entries.contains { $0.id == 0 })
        let draft = Topic(ballotQuestion: "Does a clock gain seniority each time the hour is repeated?")
        #expect(job.acceptsDraft(draft))
        job.draft = draft
        job.record(.init(preferred: .second, reason: "A new angle."), draftFirst: false)
        #expect(job.approved)
        let revised = reserve([job.reference: .adopted(job)])
        #expect(revised.available(on: 12).isEmpty)
        let returned = try #require(revised.available(on: 13).first { $0.id == 0 })
        #expect(returned.topic == draft)
        #expect(ReserveRefinement(returned) == nil)
        var next = TopicEdition(day: 13)
        let policy = EditorialPolicy(day: 13, history: [.init(day: 11, topic: draft)])
        AppealsOffice(policy: policy).complete(&next, from: revised)
        #expect(!next.slate.contains(draft))
        #expect(!next.slate.isEmpty)
        #expect(poll.options.first?.question == motion.question)
    }

    @Test func previousTwoCandidateBallotRemainsValidButCannotBeCreatedAgain() throws {
        let json = #"""
        {"day":1,"opens":0,"closes":60,"options":[{"id":0,"question":"A?"},{"id":1,"question":"B?"}],
         "counts":{},"flagged":{},"duplicates":0,"invalid":0,"recent":{}}
        """#
        var legacy = try JSONDecoder().decode(Consultation.self, from: Data(json.utf8))
        #expect(try legacy.cast(1, duplicate: false, at: 20) == .accepted)
        #expect(legacy.report(at: 60)?.winner.id == 1)
        #expect(throws: ConsultationError.invalidSlate) {
            try Consultation(day: 2, options: legacy.options, now: 100, duration: 60)
        }
    }

    @Test func aWinningAppealWithoutPriorResearchCanUseItsFirstGenuineSource() throws {
        var edition = TopicEdition(day: 9)
        edition.attempts = 2
        edition.topics = ["gates", "hats", "kites"].map { topic($0) }
        edition.topics[0].debate = Debate(thesis: "Gates guard frontiers.", antithesis: "Gates have no passports.")
        edition.reviews = edition.topics.indices.map { review($0) }
        AppealsOffice(policy: .init(day: 9, history: [])).complete(&edition, from: NationalReserve())
        let options = edition.topics.indices.map {
            BallotOption(id: $0, question: edition.topics[$0].question, admission: .appeal)
        }
        let poll = try Consultation(day: 9, options: options, now: 10, duration: 60)
        let item = try WinningCase(poll: poll, edition: edition, now: 70)
        #expect(item.initial.priorQueries.isEmpty)
        #expect(item.initial.sources.isEmpty)
        let receipt = SearchEvidence(retrievedAt: Date(timeIntervalSince1970: 75), sources: [
            SearchSource(url: "https://example.org/border", excerpt: "A gate is a movable barrier.")
        ])
        let finding = WebFinding(summary: "Immunity is denied.", citations: [1],
                                 reason: "A gate cannot present travel documents.", position: .antithesis)
        let steps: [InvestigationStep] = [.requested("gate function"), .received(receipt), .cited(finding)]
        let progress = InvestigationProgress(steps: item.initial.steps + steps)
        #expect(progress.screeningSourceCount == 0)
        let decree = try Decree(case: item, progress: progress, issuedAt: Date(timeIntervalSince1970: 80))
        #expect(decree.sources == ["https://example.org/border"])
        edition.admissions?[0] = SpecialAdmission(route: .appeal, screening: .verified(receipt))
        #expect(throws: ConsultationError.invalidSlate) { try WinningCase(poll: poll, edition: edition, now: 70) }
    }
}
