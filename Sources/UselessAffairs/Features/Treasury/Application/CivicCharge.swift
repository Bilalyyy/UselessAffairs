import Foundation

/// Each service can be performed once per case. A count covers the entire
/// certified return, so the Treasury never needs a voter or a candidate ID.
enum CivicService: String, Codable, Sendable {
    case opening, counting, publication, narration

    var rate: Int {
        switch self {
        case .opening: 500
        case .counting: 10
        case .publication: 250
        case .narration: 1
        }
    }
}

struct CivicCharge: Sendable, Equatable {
    let service: CivicService
    let recordedAt: Date
    let units: Int
    let amount: Int
}

/// A poll without votes still incurs the opening fee, with no additional posting at transfer.
enum CivicEvent: Sendable {
    case opening
    case counting(accepted: Int)
    case publication
    case narration(cpuSeconds: Int)

    func charge(at date: Date) -> CivicCharge? {
        let service: CivicService
        let units: Int
        switch self {
        case .opening: (service, units) = (.opening, 1)
        case .counting(let accepted): (service, units) = (.counting, accepted)
        case .publication: (service, units) = (.publication, 1)
        case .narration(let seconds): (service, units) = (.narration, seconds)
        }
        guard units > 0 else { return nil }
        return CivicCharge(service: service, recordedAt: date, units: units, amount: service.rate * units)
    }
}
