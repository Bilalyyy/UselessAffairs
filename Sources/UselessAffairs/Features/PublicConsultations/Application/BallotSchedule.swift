import Foundation

/// The edition key follows the closing date in Paris. Quotas and Treasury
/// entries always follow the UTC instant the work actually takes place.
enum BallotSchedule: String, Sendable {
    case paris, duration, sessions

    struct Window: Sendable {
        let day: Int
        let end: TimeInterval
    }

    func window(at time: TimeInterval) throws -> Window {
        switch self {
        case .sessions:
            let next = Sitting(at: time).next
            return Window(day: next.id, end: next.start)
        case .duration:
            let day = Int(time / 86_400)
            return Window(day: day, end: Double(day + 1) * 86_400)
        case .paris:
            guard let paris = TimeZone(identifier: "Europe/Paris") else { throw ConsultationError.configuration }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = paris
            // Strictly after the instant: at 09:00:00 the next edition owns
            // the clock. A civil day can span 23 or 25 hours across DST.
            guard let deadline = calendar.nextDate(
                after: Date(timeIntervalSince1970: time),
                matching: DateComponents(hour: 9, minute: 0, second: 0), matchingPolicy: .strict
            ) else { throw ConsultationError.configuration }
            let end = deadline.timeIntervalSince1970
            // 09:00 in Paris always falls on the same calendar date in UTC.
            return Window(day: Int(end / 86_400), end: end)
        }
    }
}
