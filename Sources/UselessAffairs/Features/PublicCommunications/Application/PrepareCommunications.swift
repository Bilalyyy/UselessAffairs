import Foundation

enum CommunicationError: Error { case invalidReservation, invalidConfiguration, invalidChannel, unconfirmedDraft }

/// Only public record identifiers cross the transactional outbox.
enum PressEvent: Codable, Equatable, Sendable {
    case opening(day: Int)
    case decree(publicationID: Int)

    var key: String {
        switch self {
        case .opening(let day): "opening-\(day)"
        case .decree(let id): "decree-\(id)"
        }
    }
}

protocol CommunicationOutbox: Sendable {
    func pending(at time: TimeInterval) async throws -> [PressEvent]
    func deferVerification(of events: [PressEvent], at time: TimeInterval) async throws
    func reserve(_ event: PressEvent, channel: String, at time: TimeInterval) async throws -> Bool
    func confirm(_ event: PressEvent, draftID: String) async throws
}

protocol DraftDestination: Sendable {
    var channelID: String { get }
    func verifyPage() async throws
    func saveDraft(_ text: String) async throws -> String
}

struct PrepareCommunications: Sendable {
    struct Report: Sendable {
        var drafted = 0
        var unconfirmed: PressEvent?
    }

    let outbox: any CommunicationOutbox
    let destination: any DraftDestination
    let ballots: any LatestBallotReader
    let register: ReadDecreeRegister
    let origin: PublicOrigin?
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
        let events = try await outbox.pending(at: now())
        guard !events.isEmpty else { return report }
        // A failed read is safe to repeat. Never reserve a write for an unverified page.
        do {
            try await destination.verifyPage()
        } catch {
            try Task.checkCancellation()
            try await outbox.deferVerification(of: events, at: now())
            throw error
        }
        for event in events {
            try Task.checkCancellation()
            guard let text = try await notice(for: event),
                  try await outbox.reserve(event, channel: destination.channelID, at: now()) else { continue }
            do {
                let id = try await destination.saveDraft(text)
                try await outbox.confirm(event, draftID: id)
                report.drafted += 1
            } catch {
                // A timeout can occur after Buffer saved the draft. The reservation
                // survives a restart and prevents a second mutation for this event.
                try Task.checkCancellation()
                report.unconfirmed = event
                break
            }
        }
        return report
    }

    private func notice(for event: PressEvent) async throws -> String? {
        switch event {
        case .opening(let day):
            guard let poll = try await ballots.latestPoll(), poll.day == day, poll.isOpen(at: now()) else { return nil }
            return PressNotice.opening(poll, origin: origin)
        case .decree(let id):
            guard let entry = try await register.publication(id: id) else { return nil }
            return PressNotice.decree(entry, origin: origin)
        }
    }
}
