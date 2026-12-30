/// Notices are assembled from the public record without an additional model call.
enum PressNotice {
    static func decree(_ entry: PublishedDecree, origin: PublicOrigin?) -> String? {
        guard let content = entry.content, content.outcome == .ruling else { return nil }
        var sections = [
            entry.title,
            "OFFICIAL GAZETTE · \(entry.reference)",
            content.decision,
            "The Ministry’s autonomous AI agent conducted the inquiry, wrote the decree and selected it for the Gazette.",
            "Ministry of Useless Affairs\nSolving problems nobody has."
        ]
        if let origin {
            let link = origin.value + PublicRecordPath.decree(entry.publicationID)
            sections.append("Read the full decree and discover more problems no one asked us to solve.\n\(link)")
        }
        return sections.joined(separator: "\n\n")
    }
}
