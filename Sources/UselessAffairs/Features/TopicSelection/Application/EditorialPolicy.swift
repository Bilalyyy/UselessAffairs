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

    var comparisonWords: Set<Substring> {
        let words = Self.key(question).split(separator: " ")
        // A change of tense can change both the auxiliary and the main verb.
        // Keep short questions intact where a single word carries more weight.
        if words.count >= 8, let first = words.first,
           ["does", "do", "did", "has", "have", "had"].contains(first) {
            return Set(words.dropFirst())
        }
        return Set(words)
    }

    // Shared question openers and prepositions are poor grounds for citing a case.
    private static let commonWords: Set<Substring> = [
        "the", "are", "was", "were", "can", "could", "may", "might", "must", "should", "would",
        "does", "did", "has", "have", "had", "what", "how", "when", "where", "which", "that",
        "this", "its", "and", "for", "from", "with", "into", "after", "before", "under", "over",
        "legally", "considered", "constitute", "officially"
    ]

    static let nearDuplicateThreshold = 0.8

    static func isSubstantive(_ word: Substring) -> Bool {
        word.count > 2 && !commonWords.contains(word)
    }

    fileprivate func similarity(to other: Topic) -> Double {
        let a = comparisonWords
        let b = other.comparisonWords
        if a == b { return 1 }
        let common = a.intersection(b)
        let overlap = Double(common.count) / Double(a.count + b.count - common.count)
        // Keep near copies even for short questions. For looser matches, one
        // shared detail (a bench, for example) is insufficient to cite a case.
        if overlap >= Self.nearDuplicateThreshold { return overlap }
        let shared = common.lazy.filter(Self.isSubstantive)
        guard shared.prefix(2).count == 2 else { return 0 }
        return max(overlap, !subject.isEmpty && Self.key(subject) == Self.key(other.subject) ? 0.6 : 0)
    }

    func isNearDuplicate(of other: Topic) -> Bool {
        similarity(to: other) >= Self.nearDuplicateThreshold
    }

    func sharesResearchLead(with other: Topic) -> Bool {
        (ballotOnly != true && other.ballotOnly != true && Self.key(subject) == Self.key(other.subject))
            || (!query.isEmpty && Self.key(query) == Self.key(other.query))
    }

    func conflicts(with other: Topic) -> Bool {
        sharesResearchLead(with: other) || isNearDuplicate(of: other)
    }
}

extension Topic {
    init(ballotQuestion question: String, foundingReference: Int? = nil) {
        // Local similarity hint for retrieving precedents during review.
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

/// Keep the exact question and its edition even after the reserve expires.
struct EditorialPrecedent: Codable, Equatable, Sendable {
    let day: Int
    let question: String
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
    // Earlier journals did not record the grounds for a duplicate.
    var precedent: EditorialPrecedent? = nil
    // Stable position among fresh proposals after rejected reviews are removed.
    var stockRank: Int? = nil

    static func ranked(_ id: Int, _ verdict: EditorialVerdict, reason: String,
                       precedent: EditorialPrecedent? = nil) -> Self {
        Self(id: id, safe: verdict != .unsafe, duplicate: verdict == .duplicate,
             scores: [], reason: reason, verdict: verdict, precedent: precedent)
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

/// Resolve each review against the same archive lookup used to brief the reader.
struct EditorialMatches: Sendable {
    private var best: [(precedent: EditorialPrecedent, similarity: Double)] = []
    var references: [EditorialPrecedent] { best.map(\.precedent) }
    var nearCopy: EditorialPrecedent? {
        best.first.flatMap { $0.similarity >= Topic.nearDuplicateThreshold ? $0.precedent : nil }
    }

    init() {}

    init(for topic: Topic, in history: [ArchivedTopic]) {
        for entry in history { consider(entry, for: topic) }
    }

    // Feed the archive in descending edition and original ballot order.
    // Commit ties in arrival order, including earlier batches after the archive.
    mutating func consider(_ entry: ArchivedTopic, for topic: Topic) {
        let similarity = topic.similarity(to: entry.topic)
        guard similarity > 0 else { return }
        let index = best.firstIndex { $0.similarity < similarity } ?? best.count
        guard index < 2 else { return }
        best.insert((EditorialPrecedent(day: entry.day, question: entry.topic.question), similarity), at: index)
        if best.count > 2 { best.removeLast() }
    }

    func resolve(_ review: TopicReview, id: Int) throws -> TopicReview {
        guard let verdict = review.verdict else { throw EditorialError.invalidOutput }
        if verdict == .unsafe || verdict == .unsuitable {
            return .ranked(id, verdict, reason: review.reason)
        }
        // A local near-copy veto applies even if the reader missed the match.
        if let nearCopy {
            return .ranked(id, .duplicate, reason: "Near-identical wording to the cited question.", precedent: nearCopy)
        }
        guard verdict == .duplicate else { return .ranked(id, verdict, reason: review.reason) }
        guard let reference = review.precedent, references.contains(reference) else {
            return .ranked(id, .alternate, reason: "No matching precedent was established. Retained for appeal.")
        }
        return .ranked(id, .duplicate, reason: review.reason, precedent: reference)
    }
}

struct EditorialPolicy {
    static let callTimeoutSeconds = 120
    static let rotationDays = 30

    let day: Int
    let history: [ArchivedTopic]

    func score(_ topic: Topic, review: TopicReview, onAppeal: Bool = false) -> Int? {
        // A peculiar but researchable premise can survive a middling individual mark.
        // Recent themes affect ordering only. Safety and repetition remain vetoes.
        guard review.safe, !review.duplicate, (try? review.validate()) != nil,
              review.qualifies(onAppeal: onAppeal),
              !history.contains(where: { topic.isNearDuplicate(of: $0.topic) }) else { return nil }

        // Repetition across several days incurs each penalty once.
        let rules: [(KeyPath<Topic, String>, Int, Int)] = [
            (\.subject, Self.rotationDays, 15), (\.domain, 7, 6), (\.angle, 14, 8), (\.method, 5, 4)
        ]
        var score = review.merit
        for (field, days, penalty) in rules {
            if history.contains(where: {
                Sitting.day(of: day) - Sitting.day(of: $0.day) <= days && Topic.key($0.topic[keyPath: field]) == Topic.key(topic[keyPath: field])
            }) { score -= penalty }
        }
        return score
    }
}
