import Foundation

enum CommunicationError: Error {
    case invalidReservation, invalidConfiguration, invalidChannel, unconfirmedDelivery, inaccessibleRecord
}

enum CommunicationMode: String, Codable, Sendable {
    case draft, publish

    init(setting: String?, origin: PublicOrigin?) throws {
        guard let mode = Self(rawValue: setting ?? "draft"), mode == .draft || origin != nil else {
            throw CommunicationError.invalidConfiguration
        }
        self = mode
    }
}

struct NoticeTarget: Equatable, Sendable {
    let channel: String
    let mode: CommunicationMode
}

struct PendingNotice: Equatable, Sendable {
    let event: PressEvent
    let target: NoticeTarget?

    // A worker may downgrade a notice, never escalate or redirect it.
    // Legacy events and events created while disabled can only become drafts.
    func deliveryMode(channel: String, requested: CommunicationMode) -> CommunicationMode? {
        guard let target else { return .draft }
        guard target.channel == channel else { return nil }
        return target.mode == .publish ? requested : .draft
    }
}

/// Only public record identifiers cross the transactional outbox.
enum PressEvent: Codable, Equatable, Sendable {
    case opening(day: Int) // Retained for decoding historical receipts.
    case decree(publicationID: Int)

    var path: String {
        switch self {
        case .opening(let day): PublicRecordPath.consultation(day)
        case .decree(let id): PublicRecordPath.decree(id)
        }
    }

    var key: String {
        switch self {
        case .opening(let day): "opening-\(day)"
        case .decree(let id): "decree-\(id)"
        }
    }
}

protocol CommunicationOutbox: Sendable {
    func pending(at time: TimeInterval) async throws -> PendingNotice?
    func deferVerification(of event: PressEvent, at time: TimeInterval) async throws
    func reserve(_ event: PressEvent, channel: String, mode: CommunicationMode, at time: TimeInterval) async throws -> Bool
    func confirm(_ event: PressEvent, postID: String) async throws
}

protocol CommunicationDestination: Sendable {
    var channelID: String { get }
    func verifyPage() async throws
    func deliver(_ text: String, mode: CommunicationMode) async throws -> String
}

struct PrepareCommunications: Sendable {
    struct Report: Sendable {
        var drafted = 0
        var submitted = 0
        var deferred = 0
        var unconfirmed: PressEvent?
    }

    let outbox: any CommunicationOutbox
    let destination: any CommunicationDestination
    let register: any DecreePageReader
    var gazette: SelectGazette?
    let origin: PublicOrigin?
    var mode: CommunicationMode = .draft
    var verifyRecord: @Sendable (PublicOrigin, PressEvent) async throws -> Void = { _, _ in
        throw CommunicationError.inaccessibleRecord
    }
    var now: @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 }

    // Verification is read-only. Space out retries during a prolonged disconnection.
    static func verificationDelay(after failures: Int) -> TimeInterval {
        switch failures {
        case 0: 300
        case 1: 1_800
        default: 10_800
        }
    }

    func callAsFunction() async throws -> Report {
        var report = Report()
        var pending = try await outbox.pending(at: now())
        // Delivery retries use the persisted selection even if OpenRouter is offline.
        if pending == nil, let gazette,
           try await gazette(at: now(), target: NoticeTarget(channel: destination.channelID, mode: mode)) {
            pending = try await outbox.pending(at: now())
        }
        guard let pending, case .decree(let id) = pending.event,
              let entry = try await register.publication(id: id),
              let text = PressNotice.decree(entry, origin: origin) else { return report }
        let event = pending.event
        guard let delivery = pending.deliveryMode(channel: destination.channelID, requested: mode) else {
            try await outbox.deferVerification(of: event, at: now())
            report.deferred = 1
            return report
        }
        // A failed read is safe to repeat. Never reserve a write for an unverified page.
        try Task.checkCancellation()
        do {
            try await destination.verifyPage()
        } catch {
            try Task.checkCancellation()
            try await outbox.deferVerification(of: event, at: now())
            throw error
        }
        if delivery == .publish {
            guard let origin else { throw CommunicationError.invalidConfiguration }
            do {
                try await verifyRecord(origin, event)
            } catch {
                try Task.checkCancellation()
                try await outbox.deferVerification(of: event, at: now())
                report.deferred = 1
                return report
            }
        }
        try Task.checkCancellation()
        guard try await outbox.reserve(event, channel: destination.channelID, mode: delivery, at: now()) else {
            return report
        }
        do {
            let id = try await destination.deliver(text, mode: delivery)
            try await outbox.confirm(event, postID: id)
            switch delivery {
            case .draft: report.drafted = 1
            case .publish: report.submitted = 1
            }
        } catch {
            // A timeout can occur after Buffer accepted the post. Keep the reservation.
            try Task.checkCancellation()
            report.unconfirmed = event
        }
        return report
    }
}
