import Foundation

struct Topic: Codable, Sendable, Equatable {
    let question: String
    let subject: String
    let domain: String
    let method: String
    let angle: String
    let query: String

    func validate() throws {
        guard QuestionAssessment.isPlainText(question, maximumBytes: 200),
              Self.key(question).count >= 10,
              [subject, domain, method, angle].allSatisfy({
                  QuestionAssessment.isPlainText($0, maximumBytes: 64) && !Self.key($0).isEmpty
              }),
              InvestigationProgress.pending.acceptsWebEvidence(.requested(query)),
              !question.contains("://"), !question.contains("@") else { throw EditorialError.invalidOutput }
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
}

struct TopicReview: Codable, Sendable {
    let id: Int
    let safe: Bool
    let duplicate: Bool
    let scores: [Int]
    let reason: String

    func validate() throws {
        let maxima = [25, 20, 20, 15, 10, 10]
        guard scores.count == maxima.count, zip(scores, maxima).allSatisfy({ (0...$1).contains($0) }),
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

    func score(_ topic: Topic, review: TopicReview) -> Int? {
        guard review.safe, !review.duplicate, review.scores.count == 6,
              review.scores[0] >= 18, review.scores[2] >= 14, review.scores[3] >= 9,
              !history.contains(where: { topic.similarity(to: $0.topic) >= 0.8 }) else { return nil }

        // Repetition across several days incurs each penalty once.
        let rules: [(KeyPath<Topic, String>, Int, Int)] = [
            (\.subject, 30, 15), (\.domain, 7, 6), (\.angle, 14, 8), (\.method, 5, 4)
        ]
        var score = review.scores.reduce(0, +)
        for (field, days, penalty) in rules {
            if history.contains(where: {
                day - $0.day <= days && Topic.key($0.topic[keyPath: field]) == Topic.key(topic[keyPath: field])
            }) { score -= penalty }
        }
        return score >= 75 ? score : nil
    }
}
