import Foundation

struct CaseGalleryViewModel: Encodable {
    let state: String
    let label: String
    let path: String?
    private(set) var opensAt: Int?
    private(set) var openingUTC: String?

    init(_ access: GalleryAccess, day: Int, hasPlayer: Bool) {
        let destination = hasPlayer ? PublicRecordPath.parliamentaryGallery(day) : PublicRecordPath.parliament(day)
        switch access {
        case .closed(let reason):
            state = "closed"
            label = reason.notice
            path = nil
        case .scheduled(let time):
            state = "scheduled"
            label = "Public gallery opens in"
            path = nil
            opensAt = Int(time)
            openingUTC = Date(timeIntervalSince1970: time).formatted(Date.VerbatimFormatStyle.utcClockWithSeconds)
        case .open:
            state = "open"
            label = hasPlayer ? "Enter the public gallery" : "Open the written record"
            path = destination
        case .live:
            state = "live"
            label = hasPlayer ? "Attend the sitting" : "Follow the written record"
            path = destination
        case .adjourned:
            state = hasPlayer ? "replay" : "record"
            label = hasPlayer ? "Watch the replay" : "Read the minutes"
            path = destination
        }
    }
}
