/// Only the route is public. A ballot must never carry search queries or excerpts.
enum AdmissionRoute: Codable, Hashable, Sendable {
    case appeal
    case recall(day: Int, candidate: Int)
}

struct SpecialAdmission: Codable, Sendable {
    let route: AdmissionRoute
    let screening: Screening
}

enum Screening: Codable, Sendable {
    case verified(SearchEvidence)
    case inconclusive
    case unsearched
}

extension TopicEdition {
    func screening(for id: Int) -> Screening? {
        if let admission = admissions?[id] {
            switch (admission.route, admission.screening) {
            case (.appeal, .verified):
                return nil
            case (.recall(let origin, let candidate), _):
                guard candidate >= 0, origin >= day - NationalReserve.retentionDays,
                      origin <= day - NationalReserve.coolingDays else { return nil }
                if case .verified(let receipt) = admission.screening {
                    guard !receipt.sources.isEmpty,
                          InvestigationProgress.pending.acceptsWebEvidence(.received(receipt)) else { return nil }
                }
            default: break
            }
            return admission.screening
        }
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

    struct Entry: Sendable {
        let day: Int
        let id: Int
        let topic: Topic
        let screening: Screening
        let score: Int
        let support: Int

        // Public support can add at most five points. Abstention costs nothing.
        var merit: Int {
            let documented = if case .verified = screening { 3 } else { 0 }
            return score + support + documented
        }
    }

    let entries: [Entry]

    init() { entries = [] }

    init(_ records: [(poll: Consultation, edition: TopicEdition)], at time: Double) {
        // A second appearance consumes the recall even before the result is known.
        // Remove those entries before applying the cap so the next runners-up move up.
        let recalled = Set(records.flatMap { $0.poll.options.compactMap(\.admission) })
        let candidates = records.flatMap { poll, edition in
            Self.runnersUp(poll, edition: edition, at: time)
        }.filter { !recalled.contains(.recall(day: $0.day, candidate: $0.id)) }

        let ranked = candidates.sorted {
            if $0.merit != $1.merit { return $0.merit > $1.merit }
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

    private static func runnersUp(_ poll: Consultation, edition: TopicEdition, at time: Double) -> [Entry] {
        guard edition.day == poll.day, edition.shortlist == poll.options.map(\.id),
              poll.closes > poll.opens, let report = poll.report(at: time) else { return [] }
        return poll.options.compactMap { option in
            let id = option.id
            if case .recall = option.admission { return nil }
            guard id != report.winner.id, edition.topics.indices.contains(id), let score = edition.scores[id],
                  option.admission == edition.admissions?[id]?.route,
                  let screening = edition.screening(for: id) else { return nil }
            let topic = edition.topics[id]
            guard topic.question == option.question, topic.fictionalExhibit == option.fictionalExhibit,
                  (try? topic.validate()) != nil else { return nil }
            let votes = poll.counts[id, default: 0]
            let support = report.accepted == 0 ? 0 : 5 * votes / report.accepted
            return Entry(day: poll.day, id: id, topic: topic, screening: screening,
                         score: score, support: support)
        }
    }

    func available(on day: Int) -> [Entry] {
        entries.filter { (Self.coolingDays...Self.retentionDays).contains(day - $0.day) }
    }
}
