import Foundation

struct CaseGalleryViewModel: Encodable {
    let state: String
    let label: String
    let path: String?
    private(set) var opensAt: Int?
    private(set) var openingUTC: String?

    init(_ access: GalleryAccess, day: Int, hasPlayer: Bool) {
        let record = PublicRecordPath.parliament(day)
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
            label = "Enter the public gallery"
            path = record
        case .live:
            state = "live"
            label = "Attend the sitting"
            path = record
        case .adjourned:
            state = hasPlayer ? "replay" : "record"
            label = hasPlayer ? "Watch the replay" : "Read the minutes"
            path = hasPlayer ? PublicRecordPath.parliamentaryReplay(day) : record
        }
    }
}
