/// A frozen selection may outlive a manual opening. Check each intervening
/// public ballot once, retaining only the origins still to be confirmed.
struct BallotOpening {
    let firstDay: Int
    private let options: [BallotOption]
    private var missingOrigins: Set<Int>

    init(_ edition: TopicEdition) throws {
        guard let ids = edition.shortlist, !ids.isEmpty else { throw ConsultationError.unavailable }
        let through = edition.reviewedThrough ?? -1
        guard through < edition.day, ids.count <= TopicEdition.ballotSize else {
            throw ConsultationError.invalidSlate
        }
        if let origins = edition.stockOrigins {
            guard !origins.isEmpty, origins.count <= TopicEdition.ballotSize,
                  Set(origins).count == origins.count,
                  origins.allSatisfy({ $0.day >= 0 && $0.day < edition.day && $0.candidate >= 0 })
            else { throw ConsultationError.invalidSlate }
        }
        missingOrigins = Set(ids.compactMap { edition.stockOrigin(for: $0)?.day })
        firstDay = min(through + 1, missingOrigins.min() ?? edition.day)
        options = try ids.map { id in
            guard let topic = edition.topic(for: id) else { throw ConsultationError.invalidSlate }
            if topic.ballotOnly == true {
                guard (try? topic.validate()) != nil, edition.screening(for: id) != nil else {
                    throw ConsultationError.invalidSlate
                }
            }
            return BallotOption(id: id, question: topic.question, fictionalExhibit: topic.fictionalExhibit,
                                admission: edition.admissions?[id]?.route, foundingReference: topic.foundingReference)
        }
    }

    mutating func check(_ poll: Consultation) throws {
        missingOrigins.remove(poll.day)
        let precedents = poll.options.map { Topic(ballotQuestion: $0.question) }
        for option in options {
            // A recall may repeat its own first appearance only. Rewording
            // the question does not restore a recall already used elsewhere.
            if case .recall(let source, _) = option.admission {
                if poll.day == source { continue }
                guard !poll.options.contains(where: { $0.admission == option.admission }) else {
                    throw ConsultationError.invalidSlate
                }
            }
            let topic = Topic(ballotQuestion: option.question)
            guard !precedents.contains(where: topic.isNearDuplicate) else { throw ConsultationError.invalidSlate }
        }
    }

    func validatedOptions() throws -> [BallotOption] {
        guard missingOrigins.isEmpty else { throw ConsultationError.invalidSlate }
        return options
    }
}
