import Foundation

/// Notices are assembled from the public record without an additional model call.
enum PressNotice {
    static func opening(_ poll: Consultation, origin: PublicOrigin?) -> String {
        // Match the public ballot order. The sealed ranking and live count stay private.
        let questions = poll.options.map(\.question).sorted().enumerated().map {
            "\($0.offset + 1). \($0.element)"
        }
        let deadline = Date(timeIntervalSince1970: poll.closes).formatted(Date.VerbatimFormatStyle.utcMinute)
        var sections = [
            "PUBLIC CONSULTATION · No. \(poll.day)",
            "The Ministry of Useless Affairs invites citizens to decide which of the following matters warrants the expenditure of public funds.",
            questions.joined(separator: "\n"),
            "Voting closes on \(deadline) UTC."
        ]
        if let origin { sections.append("Cast your ballot\n" + origin.value + PublicRecordPath.consultation(poll.day)) }
        return sections.joined(separator: "\n\n")
    }

    static func decree(_ entry: PublishedDecree, origin: PublicOrigin?) -> String? {
        guard let content = entry.content else { return nil }
        var sections = [
            "MINISTERIAL DECREE · \(entry.reference)",
            entry.title,
            content.decision
        ]
        if let expenditure = entry.expenditure {
            sections.append("Recorded expenditure · \(ministerialAmount(expenditure.total))")
        }
        if let origin { sections.append("Read the decree\n" + origin.value + PublicRecordPath.decree(entry.publicationID)) }
        return sections.joined(separator: "\n\n")
    }
}
