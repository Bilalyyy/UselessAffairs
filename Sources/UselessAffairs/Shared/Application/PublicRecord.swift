import Foundation

enum PublicRecordPath {
    static func consultation(_ day: Int) -> String {
        "/consultations/\(day)"
    }

    static func decree(_ publicationID: Int) -> String {
        "/decrees/\(publicationID)"
    }

    static func ruling(_ publicationID: Int) -> String {
        decree(publicationID) + "#ruling"
    }

    static func parliament(_ day: Int) -> String {
        "/parliament/\(day)"
    }

    static func parliamentaryGallery(_ day: Int) -> String {
        "\(parliament(day))/gallery"
    }
}

extension Date.VerbatimFormatStyle {
    static let utcClockWithSeconds = Date.VerbatimFormatStyle(
        format: "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)",
        locale: Locale(identifier: "en_US_POSIX"), timeZone: .gmt, calendar: Calendar(identifier: .iso8601)
    )

    static let utcClock = Date.VerbatimFormatStyle(
        format: "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
        locale: Locale(identifier: "en_US_POSIX"), timeZone: .gmt, calendar: Calendar(identifier: .iso8601)
    )

    static let utcMinute = Date.VerbatimFormatStyle(
        format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
        locale: Locale(identifier: "en_US_POSIX"), timeZone: .gmt, calendar: Calendar(identifier: .iso8601)
    )
}
