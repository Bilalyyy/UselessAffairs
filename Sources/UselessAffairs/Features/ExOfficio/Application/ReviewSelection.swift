import Foundation

struct ReviewSelection: Sendable {
    // A late appeal can bring an old decree back into the reading room.
    static let window = 32
    let publicationID: Int
    let revision: Int
    let relatedID: Int?

    static func choose(
        from publications: [PublishedDecree], answers: [Int: Int], examined: [Int: Set<Int>]
    ) -> Self? {
        let complete = publications.filter { $0.content != nil }
        // Each citizen motion can conclude once. The number of signed answers
        // therefore identifies a new version without hashing or copying the file.
        let eligible = complete.filter {
            !(examined[$0.publicationID]?.contains(answers[$0.publicationID, default: 0]) ?? false)
        }
        guard let target = eligible.max(by: {
            (answers[$0.publicationID, default: 0], $0.publicationID) <
            (answers[$1.publicationID, default: 0], $1.publicationID)
        }) else { return nil }

        // Offer one potentially relevant precedent. Shared vocabulary is a
        // retrieval hint only. It cannot establish a conflict.
        let terms = keywords(target.title)
        var best = 0
        var relatedID: Int?
        for other in complete where other.publicationID != target.publicationID {
            let score = terms.intersection(keywords(other.title)).count
            if score > best {
                best = score
                relatedID = other.publicationID
            }
        }
        return Self(publicationID: target.publicationID, revision: answers[target.publicationID, default: 0],
                    relatedID: relatedID)
    }

    private static func keywords(_ title: String) -> Set<Substring> {
        let ignored: Set<Substring> = ["should", "would", "could", "which", "where", "under", "there", "their",
                                       "before", "after", "become", "considered", "officially", "person", "legally"]
        return Set(Topic.key(title).split(separator: " ").filter { $0.count >= 5 && !ignored.contains($0) })
    }
}
