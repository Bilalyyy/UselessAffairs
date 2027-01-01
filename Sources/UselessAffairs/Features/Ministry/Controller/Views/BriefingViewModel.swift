struct BriefingViewModel: Encodable, Sendable {
    let metadata: PageMetadata
    let navigation = SiteSection.ministry.navigation
    let poster = "/assets/ministry/briefing.jpg"
    let shareImage: String?

    // The public object is versioned by content. Playback requires no Sprite credentials.
    let videoURL = "https://mua-parliament-voices-canya.t3.tigrisfiles.io/parliament/briefing/"
        + "ministry-of-useless-affairs-d99ac0efd6065f2e.mp4"

    // The film refers to the original public record. Other installations have their own numbering.
    let decreeURL = "https://ministry-of-useless-affairs-canya.sprites.app" + PublicRecordPath.decree(142)

    init(origin: PublicOrigin? = .configured) {
        metadata = PageMetadata(
            "Official ministerial briefing",
            description: "Follow the Minister’s inquiry into the official tone of silence, from an empty ballot box to a citizen’s appeal.",
            path: "/briefing", origin: origin
        )
        shareImage = origin.map { [poster] in $0.value + poster }
    }
}
