/// Only an explicit alternate may stand on appeal. Safety and duplicate
/// vetoes are final, including on ballots retained from earlier editions.
struct AppealsOffice {
    let policy: EditorialPolicy

    func complete(_ edition: inout TopicEdition, from reserve: NationalReserve) {
        guard edition.shortlist == nil else { return }
        let ordinary = edition.ordinarySlate
        // Preserve the ordinary order whenever it permits a full slate. Include
        // alternatives in case the leading subject conflicts with every substitute.
        let alternatives = edition.ranking.filter { edition.topics.indices.contains($0) && !ordinary.contains($0) && edition.screening(for: $0) != nil }
        let direct = (ordinary + alternatives).map {
            Candidate(id: $0, topic: edition.topics[$0], score: edition.scores[$0], admission: nil)
        }
        let candidates = direct + recalls(from: reserve) + appeals(in: edition)
        var selected = fill(TopicEdition.ballotSize, after: [], using: candidates[...])
        // Exhaust compatible current slates first. A highly rated motion can
        // conflict with two other candidates and manufacture a vacancy.
        if selected.count < TopicEdition.ballotSize,
           let first = reserve.inauguralEdition, first.day < edition.day,
           Sitting.day(of: edition.day) - Sitting.day(of: first.day) <= NationalReserve.retentionDays {
            let extended = candidates + appeals(in: first)
            selected = fill(TopicEdition.ballotSize, after: [], using: extended[...])
        }
        var ids: [Int] = []
        var admissions: [Int: SpecialAdmission] = [:]
        for candidate in selected {
            let id = candidate.id ?? edition.topics.count
            if candidate.id == nil { edition.topics.append(candidate.topic) }
            admissions[id] = candidate.admission
            edition.scores[id] = candidate.score
            ids.append(id)
        }
        edition.admissions = admissions.isEmpty ? nil : admissions
        edition.shortlist = ids
    }

    private func recalls(from reserve: NationalReserve) -> [Candidate] {
        reserve.available(on: policy.day).compactMap { entry -> Candidate? in
            // A recall may bypass only its own previous appearance in the archive.
            guard !policy.history.contains(where: {
                $0.day != entry.day && entry.topic.isNearDuplicate(of: $0.topic)
            }) else { return nil }
            let route = AdmissionRoute.recall(day: entry.day, candidate: entry.id)
            return Candidate(id: nil, topic: entry.topic, score: nil,
                             admission: SpecialAdmission(route: route, screening: entry.screening))
        }
    }

    private func appeals(in edition: TopicEdition) -> [Candidate] {
        let deferred = edition.day != policy.day
        // Current reviews already arrive in preference order. Archived
        // candidates still use the rules in force when they were reviewed.
        let ranked = edition.reviews.compactMap { review -> Candidate? in
            let id = review.id
            guard !deferred, review.verdict == .alternate, (try? review.validate()) != nil,
                  edition.topics.indices.contains(id) else { return nil }
            let topic = edition.topics[id]
            guard (try? topic.validate()) != nil,
                  !policy.history.contains(where: { topic.isNearDuplicate(of: $0.topic) }) else { return nil }
            return Candidate(id: id, topic: topic, score: nil,
                             admission: SpecialAdmission(route: .appeal, screening: .unsearched))
        }
        let archived = edition.reviews.compactMap { review -> Candidate? in
            guard review.verdict == nil else { return nil }
            let id = review.id
            guard edition.topics.indices.contains(id), edition.shortlist?.contains(id) != true,
                  edition.screening(for: id) == nil else { return nil }
            let topic = edition.topics[id]
            guard (try? topic.validate()) != nil,
                  let score = policy.score(topic, review: review, onAppeal: true) else { return nil }
            let searched = edition.checks[id] != nil || edition.decisions.contains { $0.id == id }
            let admission = SpecialAdmission(route: .appeal, screening: searched ? .inconclusive : .unsearched,
                                             inauguralReview: deferred ? review : nil)
            return Candidate(id: deferred ? nil : id, topic: topic, score: score,
                             creativity: review.creativeMerit, admission: admission)
        }.sorted { lhs, rhs in
            if lhs.score != rhs.score { return (lhs.score ?? 0) > (rhs.score ?? 0) }
            if lhs.creativity != rhs.creativity { return lhs.creativity > rhs.creativity }
            return (lhs.id ?? .max) < (rhs.id ?? .max)
        }
        return ranked + archived
    }

    private struct Candidate {
        let id: Int?
        let topic: Topic
        let score: Int?
        var creativity = 0
        let admission: SpecialAdmission?
    }

    // A first choice can conflict with two otherwise compatible alternatives.
    // Look ahead at most three seats before declaring the slate incomplete.
    private func fill(_ seats: Int, after chosen: [Topic], using candidates: ArraySlice<Candidate>) -> [Candidate] {
        guard seats > 0 else { return [] }
        var best: [Candidate] = []
        for (index, next) in candidates.enumerated() {
            guard !chosen.contains(where: next.topic.conflicts) else { continue }
            let rest = fill(seats - 1, after: chosen + [next.topic], using: candidates.dropFirst(index + 1))
            if rest.count + 1 > best.count { best = [next] + rest }
            if best.count == seats { break }
        }
        return best
    }
}
