/// Only the route is public. A ballot must never carry search queries or excerpts.
enum AdmissionRoute: Codable, Hashable, Sendable {
    case appeal
    case recall(day: Int, candidate: Int)
}

struct SpecialAdmission: Codable, Sendable {
    let route: AdmissionRoute
    let screening: Screening
    // The first edition predates appeals. Keep the original review privately
    // if an unheard submission eventually stands for its first public vote.
    var inauguralReview: TopicReview? = nil
}

enum Screening: Codable, Sendable {
    case verified(SearchEvidence)
    case inconclusive
    case unsearched
}

extension TopicEdition {
    func screening(for id: Int) -> Screening? {
        guard let topic = topic(for: id) else { return nil }
        // Recheck the sealed route before opening a poll, recalling a matter or
        // starting the inquiry. New questions never inherit a research receipt.
        if topic.ballotOnly == true {
            let readings = reviews.filter { $0.id == id }
            switch admissions?[id]?.route {
            case .recall(let origin, let candidate):
                guard candidate >= 0, NationalReserve.eligible(origin, on: day), readings.isEmpty,
                      case .unsearched = admissions?[id]?.screening else { return nil }
            case .appeal:
                guard readings.count == 1, let reading = readings.first, reading.verdict == .alternate,
                      (try? reading.validate()) != nil, case .unsearched = admissions?[id]?.screening else { return nil }
            case nil:
                return readings.count == 1 && readings.first?.admitted == true ? .unsearched : nil
            }
        }
        if let admission = admissions?[id] {
            switch (admission.route, admission.screening) {
            case (.appeal, .verified):
                return nil
            case (.recall(let origin, let candidate), _):
                guard candidate >= 0, NationalReserve.eligible(origin, on: day) else { return nil }
                if case .verified(let receipt) = admission.screening {
                    guard !receipt.sources.isEmpty,
                          InvestigationProgress.pending.acceptsWebEvidence(.received(receipt)) else { return nil }
                }
            default: break
            }
            return admission.screening
        }
        if reviews.contains(where: { $0.id == id && $0.admitted }) { return .unsearched }
        guard let decision = decisions.first(where: { $0.id == id }),
              let evidence = checks[id], decision.source > 0,
              decision.source <= evidence.sources.count,
              InvestigationProgress.pending.acceptsWebEvidence(.received(evidence)) else { return nil }
        return .verified(evidence)
    }
}

/// The reserve is a bounded projection of the durable electoral register.
/// Replaying a closure cannot add a second copy or consume any provider quota.
struct NationalReserve: Sendable {
    static let capacity = 20
    static let retentionDays = 30
    static let coolingDays = 3

    enum Refinement: Sendable {
        case unchanged
        case adopted(ReserveRefinement)
    }

    struct Entry: Sendable {
        let day: Int
        let id: Int
        let topic: Topic
        let screening: Screening
        let support: Double
        // Only untouched matters can receive a new editorial brief.
        let review: TopicReview?
        // A published open debate can be edited, but never recalled verbatim.
        var requiresRevision = false
        var ballotPlace: Int = 0
    }

    let entries: [Entry]
    let inauguralEdition: TopicEdition?

    init() {
        entries = []
        inauguralEdition = nil
    }

    init(_ records: [(poll: Consultation, edition: TopicEdition)], at time: Double,
         firstDay: Int? = nil, ballots: [Consultation]? = nil, openDebates: [Int: String] = [:],
         refinements: [AdmissionRoute: Refinement] = [:], forEdition: Int? = nil) {
        // Only the original two-choice launch ballot missed the appeals procedure.
        // These submissions never stood for election and occupy no reserve seats.
        inauguralEdition = records.first { poll, edition in
            poll.closes <= time && Self.allowsInauguralAppeals(poll, edition: edition, firstDay: firstDay)
        }?.edition
        // A second appearance consumes the recall even before the result is known.
        // Remove those entries before applying the cap so the next runners-up move up.
        // The public record survives quarantine of the private editorial file.
        let recalled = Set((ballots ?? records.map(\.poll)).flatMap { $0.options.compactMap(\.admission) })
        let candidates = records.flatMap { poll, edition in
            Self.candidates(poll, edition: edition, at: time, openQuestion: openDebates[poll.day],
                            refinements: refinements)
        }.filter { !recalled.contains(.recall(day: $0.day, candidate: $0.id)) }

        let ranked = candidates.sorted {
            // A few hours of new finalists could otherwise displace every
            // eligible runner-up before the three-day cooling period ends.
            if let day = forEdition, Sitting.isSession(day) {
                let left = !$0.requiresRevision && Self.eligible($0.day, on: day)
                let right = !$1.requiresRevision && Self.eligible($1.day, on: day)
                if left != right { return left }
            }
            if $0.support != $1.support { return $0.support > $1.support }
            // A share of the vote and a place on the sealed slate have
            // the same meaning across every generation of editorial rules.
            if $0.ballotPlace != $1.ballotPlace { return $0.ballotPlace < $1.ballotPlace }
            if $0.day != $1.day { return $0.day > $1.day }
            return $0.id < $1.id
        }
        var distinct: [Entry] = []
        for entry in ranked where !distinct.contains(where: { $0.topic.isNearDuplicate(of: entry.topic) }) {
            distinct.append(entry)
            if distinct.count == Self.capacity { break }
        }
        entries = distinct
    }

    // Only the historic two-choice public vote predates ordinary appeals.
    // An immediate selection with voting disabled never qualified.
    static func allowsInauguralAppeals(_ poll: Consultation, edition: TopicEdition, firstDay: Int?) -> Bool {
        poll.day == firstDay && poll.day == edition.day && poll.options.count == 2
            && poll.closes > poll.opens && edition.shortlist == poll.options.map(\.id)
            && edition.admissions == nil
    }

    private static func candidates(
        _ poll: Consultation, edition: TopicEdition, at time: Double, openQuestion: String?,
        refinements: [AdmissionRoute: Refinement]
    ) -> [Entry] {
        guard edition.day == poll.day, edition.shortlist == poll.options.map(\.id),
              poll.closes > poll.opens, let report = poll.report(at: time) else { return [] }
        return poll.options.enumerated().compactMap { place, option in
            let id = option.id
            if case .recall = option.admission { return nil }
            let winner = id == report.winner.id
            guard !winner || openQuestion == option.question,
                  let topic = edition.topic(for: id),
                  option.admission == edition.admissions?[id]?.route,
                  let screening = edition.screening(for: id) else { return nil }
            guard topic.foundingReference == option.foundingReference,
                  topic.question == option.question, topic.fictionalExhibit == option.fictionalExhibit,
                  (try? topic.validate()) != nil else { return nil }
            let votes = poll.counts[id, default: 0]
            let support = report.accepted == 0 ? 0 : Double(votes) / Double(report.accepted)
            let review = edition.admissions?[id]?.inauguralReview ?? edition.reviews.first { $0.id == id }
            guard review?.verdict != nil || edition.scores[id] != nil else { return nil }
            let decision = refinements[.recall(day: poll.day, candidate: id)]
            // A future change to the scoring rules cannot reopen a recorded decision.
            if case .adopted(let job) = decision, job.original == topic, job.isReconsideration == winner,
               let review, job.marks == review.scores, (try? review.validate()) != nil,
               job.feedback == nil || job.feedback == review.reason,
               let draft = job.draft, job.approved, job.permits(draft, history: []) {
                return Entry(day: poll.day, id: id, topic: draft,
                             screening: draft.ballotOnly == true ? .unsearched : screening,
                             support: support, review: nil,
                             ballotPlace: place)
            }
            let entry = Entry(day: poll.day, id: id, topic: topic, screening: screening,
                              support: support, review: decision == nil ? review : nil,
                              requiresRevision: winner, ballotPlace: place)
            // A failed or ineligible reconsideration must not occupy a seat indefinitely.
            if winner && ReserveRefinement(entry) == nil { return nil }
            return entry
        }
    }

    static func eligible(_ origin: Int, on day: Int) -> Bool {
        let age = Sitting.day(of: day) - Sitting.day(of: origin)
        return (coolingDays...retentionDays).contains(age)
    }

    func available(on day: Int) -> [Entry] {
        entries.filter { !$0.requiresRevision && Self.eligible($0.day, on: day) }
    }
}
