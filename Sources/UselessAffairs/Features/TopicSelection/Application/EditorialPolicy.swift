import Foundation

struct Topic: Codable, Sendable, Equatable {
    let question: String
    let subject: String
    let domain: String
    let method: String
    let angle: String
    let query: String
    // Earlier editions have no adversarial briefs or fictional filings.
    var debate: Debate? = nil
    var fictionalExhibit: String? = nil
    var foundingReference: Int? = nil

    func validate() throws {
        if let debate {
            let positions = [debate.thesis, debate.antithesis]
            guard positions.allSatisfy(Self.validBrief),
                  Self.key(debate.thesis) != Self.key(debate.antithesis),
                  Set(positions.map(Self.key)).isDisjoint(with: [Self.key(question), Self.key(query)])
            else { throw EditorialError.invalidOutput }
        }
        if let fictionalExhibit {
            guard debate != nil, Self.validBrief(fictionalExhibit) else { throw EditorialError.invalidOutput }
        }
        guard QuestionAssessment.isPlainText(question, maximumBytes: 200),
              Self.key(question).count >= 10,
              [subject, domain, method, angle].allSatisfy({
                  QuestionAssessment.isPlainText($0, maximumBytes: 64) && !Self.key($0).isEmpty
              }),
              InvestigationProgress.pending.acceptsWebEvidence(.requested(query)),
              !question.contains("://"), !question.contains("@") else { throw EditorialError.invalidOutput }
    }

    private static func validBrief(_ text: String) -> Bool {
        QuestionAssessment.isPlainText(text, maximumBytes: 160) && key(text).count >= 10
            && !text.contains("://") && !text.contains("@") && !text.lowercased().contains("www.")
    }

    static func key(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                     locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
    }

    func similarity(to other: Topic) -> Double {
        let a = Set(Self.key(question).split(separator: " "))
        let b = Set(Self.key(other.question).split(separator: " "))
        if a == b { return 1 }
        let overlap = Double(a.intersection(b).count) / Double(max(1, a.union(b).count))
        return max(overlap, Self.key(subject) == Self.key(other.subject) ? 0.6 : 0)
    }

    func isNearDuplicate(of other: Topic) -> Bool {
        similarity(to: other) >= 0.8
    }

    func conflicts(with other: Topic) -> Bool {
        Self.key(subject) == Self.key(other.subject) || Self.key(query) == Self.key(other.query)
            || isNearDuplicate(of: other)
    }
}

struct TopicReview: Codable, Sendable {
    let id: Int
    let safe: Bool
    let duplicate: Bool
    let scores: [Int]
    let reason: String

    static let legacyCriteria = [
        ("uselessness", 25), ("comedy", 20), ("originality", 20),
        ("feasibility", 15), ("decree", 10), ("appeal", 10)
    ]

    static func weightedPoints(_ rating: Int, maximum: Int) -> Int {
        (rating * maximum + 5) / 10
    }

    // Every weight is at least ten, so each whole rating maps to distinct points.
    // Older assessments can contain points outside the current rating scale.
    static func percentage(_ points: Int, maximum: Int) -> Double {
        if let rating = (0...10).first(where: { weightedPoints($0, maximum: maximum) == points }) {
            return Double(rating * 10)
        }
        return Double(points) * 100 / Double(maximum)
    }

    // Bring originality (/15) and legacy comedy plus originality (/40)
    // onto one exact scale when inaugural appeals meet new submissions.
    var creativeMerit: Int {
        if let assessment { return assessment.originality * 8 }
        guard scores.count == Self.legacyCriteria.count else { return 0 }
        return (scores[1] + scores[2]) * 3
    }

    var assessment: InstitutionalAssessment? { InstitutionalAssessment(points: scores) }
    var merit: Int { assessment?.merit ?? scores.reduce(0, +) }

    func qualifies(onAppeal: Bool) -> Bool {
        if let assessment { return assessment.qualifies(onAppeal: onAppeal) }
        return scores.count == Self.legacyCriteria.count && scores[0] >= 13 && merit >= (onAppeal ? 45 : 50)
    }

    static func excluded(id: Int) -> Self {
        Self(id: id, safe: false, duplicate: false, scores: InstitutionalAssessment.criteria.map { _ in 0 },
             reason: "Excluded because the assessment was malformed.")
    }

    func validate() throws {
        let legacy = scores.count == Self.legacyCriteria.count
            && zip(scores, Self.legacyCriteria).allSatisfy { (0...$1.1).contains($0) }
        guard legacy || assessment != nil,
              QuestionAssessment.isPlainText(reason, maximumBytes: 240) else { throw EditorialError.invalidOutput }
    }
}

struct ArchivedTopic: Sendable {
    let day: Int
    let topic: Topic
}

struct EditorialPolicy {
    let day: Int
    let history: [ArchivedTopic]

    func closest(to topic: Topic) -> [String] {
        // Retain just two matches. Archive order breaks ties in favor of recent ballots.
        var matches: [(question: String, similarity: Double)] = []
        for entry in history {
            let similarity = topic.similarity(to: entry.topic)
            guard similarity > 0 else { continue }
            let index = matches.firstIndex { $0.similarity < similarity } ?? matches.count
            guard index < 2 else { continue }
            matches.insert((entry.topic.question, similarity), at: index)
            if matches.count > 2 { matches.removeLast() }
        }
        return matches.map(\.question)
    }

    func score(_ topic: Topic, review: TopicReview, onAppeal: Bool = false) -> Int? {
        // A peculiar but researchable premise can survive a middling individual mark.
        // Recent themes affect ordering only. Safety and repetition remain vetoes.
        guard review.safe, !review.duplicate, (try? review.validate()) != nil,
              review.qualifies(onAppeal: onAppeal),
              !history.contains(where: { topic.isNearDuplicate(of: $0.topic) }) else { return nil }

        // Repetition across several days incurs each penalty once.
        let rules: [(KeyPath<Topic, String>, Int, Int)] = [
            (\.subject, 30, 15), (\.domain, 7, 6), (\.angle, 14, 8), (\.method, 5, 4)
        ]
        var score = review.merit
        for (field, days, penalty) in rules {
            if history.contains(where: {
                day - $0.day <= days && Topic.key($0.topic[keyPath: field]) == Topic.key(topic[keyPath: field])
            }) { score -= penalty }
        }
        return score
    }
}
