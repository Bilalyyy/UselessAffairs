/// A nomination describes an inquiry, never a finding. References are permanent
/// so a failed candidacy can return from the reserve under its original authorship.
struct FoundingCommission: Sendable {
    static let catalogue: [Topic] = [
        motion(
            1, "Must a broken escalator be legally reclassified as an ordinary staircase?",
            subject: "escalator", domain: "transport", method: "classification", angle: "loss of function",
            query: "stationary escalator step dimensions compared to stairs",
            thesis: "Once motion ceases, every step is taken by the passenger.",
            antithesis: "An interruption of service does not alter the installed equipment."
        ),
        motion(
            2, "Does a person waiting alone constitute a queue?",
            subject: "queue", domain: "social conventions", method: "definition", angle: "minimum membership",
            query: "queueing theory single customer waiting line definition",
            thesis: "The first arrival acquires priority before a second person appears.",
            antithesis: "A person cannot be ahead of anyone until someone else arrives."
        ),
        motion(
            3, "Has an automatic door committed a service error if it opens for someone merely passing by?",
            subject: "automatic door", domain: "architecture", method: "sensor analysis", angle: "unsolicited service",
            query: "automatic sliding door activation sensor pedestrian cross traffic",
            thesis: "The door has supplied access that nobody requested.",
            antithesis: "A duty to anticipate entry necessarily precedes proof of intent."
        ),
        motion(
            4, "May a sock found after the purchase of a replacement pair claim reinstatement?",
            subject: "sock", domain: "clothing", method: "matching", angle: "reinstatement",
            query: "matching socks textile wear elasticity after washing",
            thesis: "The recovered article remains the closest match to its surviving partner.",
            antithesis: "The vacancy ceased to exist when a complete pair was appointed."
        ),
        motion(
            5, "After how many minutes does an unannounced visit become temporary occupation of the premises?",
            subject: "visit", domain: "hospitality", method: "duration", angle: "change of tenure",
            query: "time use survey duration social visits at home",
            thesis: "Continued possession of the best chair amounts to occupation.",
            antithesis: "A guest remains a guest for as long as the host keeps offering tea."
        ),
        motion(
            6, "When must a ‘Temporarily Closed’ sign be removed on grounds that its claim is no longer credible?",
            subject: "closure sign", domain: "commerce", method: "time limits", angle: "expiry",
            query: "business listing temporary closure duration reopening guidance",
            thesis: "A notice without an end date eventually becomes a permanent fixture.",
            antithesis: "The intention to reopen survives repeated postponement."
        ),
        motion(
            7, "At what distance does holding a door open for someone oblige them to run?",
            subject: "door holding", domain: "etiquette", method: "distance", angle: "involuntary haste",
            query: "door holding pedestrian distance walking speed social coordination",
            thesis: "The beneficiary must minimise the time donated by the holder.",
            antithesis: "No pedestrian has agreed to the accelerated terms of entry."
        ),
        motion(
            8, "Does a snowman built on a public pavement constitute temporary occupation of public land?",
            subject: "snowman", domain: "public space", method: "footprint", angle: "temporary occupation",
            query: "snowman melting snow density temperature sunlight",
            thesis: "The figure occupies a fixed area until its complete dissolution.",
            antithesis: "The snow already occupied public land before it was assembled."
        ),
        motion(
            9, "How many grains of rice may remain on a plate for it to be declared empty?",
            subject: "rice", domain: "dining", method: "residue measurement", angle: "tolerance",
            query: "cooked rice grain weight portion size measurement",
            thesis: "Any countable remainder defeats a declaration of emptiness.",
            antithesis: "A collection too small to constitute a mouthful is merely a trace."
        ),
        motion(
            10, "Must a person who forgets why they entered a room leave before entering it again?",
            subject: "forgotten errand", domain: "memory", method: "recall experiment", angle: "procedural reset",
            query: "doorway effect memory event boundaries returning to previous room",
            thesis: "The original purpose must be recovered at the point of departure.",
            antithesis: "A second crossing risks extinguishing the memory of the first."
        ),
        motion(
            11, "Is a dog that barks at every postal delivery engaged in professional surveillance?",
            subject: "watchdog", domain: "employment", method: "behavioural observation", angle: "occupational status",
            query: "domestic dogs barking response regular visitors delivery workers",
            thesis: "Attendance is regular and every arrival is reported immediately.",
            antithesis: "Repeated announcements do not establish a contract of service."
        ),
        motion(
            12, "Are passengers who walk up an escalator entitled to an electricity rebate?",
            subject: "escalator", domain: "energy", method: "energy accounting", angle: "personal contribution",
            query: "escalator electricity consumption passenger load walking climbing energy",
            thesis: "The passenger contributes part of the effort required for the ascent.",
            antithesis: "The machinery continues to offer the full journey to every rider."
        )
    ]

    private static func motion(
        _ reference: Int, _ question: String, subject: String, domain: String, method: String,
        angle: String, query: String, thesis: String, antithesis: String
    ) -> Topic {
        Topic(question: question, subject: subject, domain: domain, method: method, angle: angle,
              query: query, debate: Debate(thesis: thesis, antithesis: antithesis), foundingReference: reference)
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
