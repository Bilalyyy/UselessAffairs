/// Notices are assembled from the public record without an additional model call.
enum PressNotice {
    static func decree(_ entry: PublishedDecree, origin: PublicOrigin?) -> String? {
        guard let content = entry.content, content.outcome == .ruling else { return nil }
        var sections = [
            entry.title,
            "OFFICIAL GAZETTE · \(entry.reference)",
            content.decision,
            "Ministry of Useless Affairs\nSolving problems nobody has."
        ]
        if let origin { sections.append("Read the decree\n" + origin.value + PublicRecordPath.decree(entry.publicationID)) }
        return sections.joined(separator: "\n\n")
    }
}
