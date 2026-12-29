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

    // A missing flag identifies an archived dossier with its own research lead.
    var ballotOnly: Bool? = nil

    func validate() throws {
        if ballotOnly == true {
            guard debate == nil, fictionalExhibit == nil, query.isEmpty,
                  QuestionAssessment.isPlainText(question, maximumBytes: 200),
                  question.last == "?", question.filter({ $0 == "?" }).count == 1,
                  Self.key(question).count >= 10, question.contains(where: { $0.isLetter }),
                  !question.contains("://"), !question.contains("@"), !question.lowercased().contains("www.")
            else { throw EditorialError.invalidOutput }
            return
        }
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

    private var comparisonWords: Set<Substring> {
        let words = Self.key(question).split(separator: " ")
        // A change of tense can change both the auxiliary and the main verb.
        // Keep short questions intact where a single word carries more weight.
        if words.count >= 8, let first = words.first,
           ["does", "do", "did", "has", "have", "had"].contains(first) {
            return Set(words.dropFirst())
        }
        return Set(words)
    }

    func similarity(to other: Topic) -> Double {
        let a = comparisonWords
        let b = other.comparisonWords
        if a == b { return 1 }
        let overlap = Double(a.intersection(b).count) / Double(max(1, a.union(b).count))
        return max(overlap, !subject.isEmpty && Self.key(subject) == Self.key(other.subject) ? 0.6 : 0)
    }

    func isNearDuplicate(of other: Topic) -> Bool {
        similarity(to: other) >= 0.8
    }

    func conflicts(with other: Topic) -> Bool {
        (ballotOnly != true && other.ballotOnly != true && Self.key(subject) == Self.key(other.subject))
            || (!query.isEmpty && Self.key(query) == Self.key(other.query))
            || isNearDuplicate(of: other)
    }
}

extension Topic {
    init(ballotQuestion question: String, foundingReference: Int? = nil) {
        // Bounded keywords keep the generator away from past subjects without
        // showing it complete sentences to imitate. Only the reviewer sees those.
        let keywords: [Substring] = Self.key(question).split(separator: " ").filter {
            $0.count > 2 && !["the", "should", "must", "does", "can", "may", "for", "from", "when"].contains($0)
        }
        let hint = keywords.prefix(5).joined(separator: " ")
        self.init(question: question, subject: hint, domain: "", method: "", angle: "", query: "",
                  foundingReference: foundingReference, ballotOnly: true)
    }
}

enum EditorialVerdict: String, CaseIterable, Codable, Sendable {
    case eligible, alternate, duplicate, unsafe, unsuitable
}

struct TopicReview: Codable, Sendable {
    let id: Int
    let safe: Bool
    let duplicate: Bool
    let scores: [Int]
    let reason: String

    // Array order is the independent reader's preference. Numeric marks
    // remain readable for historical votes and the inaugural appeals.
    var verdict: EditorialVerdict? = nil

    static func ranked(_ id: Int, _ verdict: EditorialVerdict, reason: String) -> Self {
        Self(id: id, safe: verdict != .unsafe, duplicate: verdict == .duplicate,
             scores: [], reason: reason, verdict: verdict)
    }

    var admitted: Bool {
        verdict == .eligible && (try? validate()) != nil
    }

    static let legacyCriteria = [
        ("uselessness", 25), ("comedy", 20), ("originality", 20),
        ("feasibility", 15), ("decree", 10), ("appeal", 10)
    ]

    static func weightedPoints(_ rating: Int, maximum: Int) -> Int {
        (rating * maximum + 5) / 10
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

    func validate() throws {
        if let verdict {
            guard safe == (verdict != .unsafe), duplicate == (verdict == .duplicate), scores.isEmpty,
                  QuestionAssessment.isPlainText(reason, maximumBytes: 240),
                  !reason.contains("://"), !reason.contains("@") else { throw EditorialError.invalidOutput }
            return
        }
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
