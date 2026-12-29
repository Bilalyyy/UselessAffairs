/// A nomination describes an inquiry, never a finding. References are permanent
/// so a failed candidacy can return from the reserve under its original authorship.
struct FoundingCommission: Sendable {
    static let catalogue: [Topic] = [
        Topic(ballotQuestion: "Must a broken escalator be legally reclassified as an ordinary staircase?", foundingReference: 1),
        Topic(ballotQuestion: "Does a person waiting alone constitute a queue?", foundingReference: 2),
        Topic(ballotQuestion: "Has an automatic door committed a service error if it opens for someone merely passing by?", foundingReference: 3),
        Topic(ballotQuestion: "May a sock found after the purchase of a replacement pair claim reinstatement?", foundingReference: 4),
        Topic(ballotQuestion: "After how many minutes does an unannounced visit become temporary occupation of the premises?", foundingReference: 5),
        Topic(ballotQuestion: "When must a ‘Temporarily Closed’ sign be removed on grounds that its claim is no longer credible?", foundingReference: 6),
        Topic(ballotQuestion: "At what distance does holding a door open for someone oblige them to run?", foundingReference: 7),
        Topic(ballotQuestion: "Does a snowman built on a public pavement constitute temporary occupation of public land?", foundingReference: 8),
        Topic(ballotQuestion: "How many grains of rice may remain on a plate for it to be declared empty?", foundingReference: 9),
        Topic(ballotQuestion: "Must a person who forgets why they entered a room leave before entering it again?", foundingReference: 10),
        Topic(ballotQuestion: "Is a dog that barks at every postal delivery engaged in professional surveillance?", foundingReference: 11),
        Topic(ballotQuestion: "Are passengers who walk up an escalator entitled to an electricity rebate?", foundingReference: 12),
    ]

    // A rewrite keeps its own attribution, but cannot take another motion's wording.
    static func copiesAnotherMotion(_ topic: Topic) -> Bool {
        catalogue.contains { $0.foundingReference != topic.foundingReference && topic.isNearDuplicate(of: $0) }
    }

    // A full opening batch avoids a generation call. Later batches leave the
    // remaining positions to the agent, even if the catalogue runs short.
    func nominations(seats: Int, history: [ArchivedTopic]) throws -> [Topic] {
        guard seats > 0 else { return [] }
        let limit = seats == TopicEdition.ballotSize ? TopicEdition.batchSize : seats
        var result: [Topic] = []
        for topic in Self.catalogue {
            guard !history.contains(where: { $0.topic.conflicts(with: topic) }),
                  !result.contains(where: topic.conflicts) else { continue }
            try topic.validate()
            result.append(topic)
            if result.count == limit { break }
        }
        return result
    }
}

extension TopicEdition {
    /// Called only for an opened ballot. An appeal or a recall can fill a
    /// vacancy, but cannot establish readiness for greater autonomy.
    var nextFoundingSeats: Int {
        guard let foundingSeats else { return Self.ballotSize }
        guard foundingSeats > 0, let shortlist, shortlist.count == Self.ballotSize,
              shortlist.allSatisfy({ admissions?[$0] == nil && screening(for: $0) != nil })
        else { return foundingSeats }
        return foundingSeats - 1
    }
}
