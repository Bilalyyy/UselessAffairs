import Foundation

/// The writer receives only the parts of the dossier assigned to this turn.
struct ParliamentaryBrief: Sendable {
    let question: String?
    let positionToDefend: String?
    let selectionReason: String
    let acceptedVotes: Int
    let winningVotes: Int
    let fictionalExhibit: String?
    let excerpts: [String]
    let precedent: DebateMatter.Precedent?
    let turn: ParliamentaryTurn
    let member: Parliamentarian
    let record: [Intervention]
    let timeout: Duration

    struct Intervention: Sendable {
        let office: String
        let member: Parliamentarian
        let text: String
    }
}

struct ParliamentaryCall: Sendable {
    let matter: DebateMatter
    let cast: ParliamentaryCast
    let turn: ParliamentaryTurn
    let previous: [String]
    let timeout: Duration

    var brief: ParliamentaryBrief {
        // The Minister's random A/B order has no bearing on the offices of the House.
        let question: String?
        let position: String?
        switch turn {
        case .motion, .reply:
            question = matter.question
            position = matter.positions.thesis
        case .opposition, .rebuttal:
            // Challenge the actual proposal on the floor, even if the ballot was ambiguous.
            question = nil
            position = matter.positions.antithesis
        case .adjournment:
            question = matter.question
            position = nil
        }
        let record = zip(ParliamentaryTurn.allCases, previous).map { turn, line in
            ParliamentaryBrief.Intervention(office: turn.office, member: cast.member(for: turn), text: line)
        }
        return ParliamentaryBrief(
            question: question, positionToDefend: position, selectionReason: matter.selectionReason,
            acceptedVotes: matter.acceptedVotes, winningVotes: matter.winningVotes,
            fictionalExhibit: matter.fictionalExhibit, excerpts: matter.excerpts, precedent: matter.precedent,
            turn: turn, member: cast.member(for: turn), record: record, timeout: timeout
        )
    }
}

protocol ParliamentaryClerk: Sendable {
    func reserve(day: Int, at time: TimeInterval) async throws -> ParliamentaryCall?
    func file(_ line: String, for call: ParliamentaryCall, at time: TimeInterval) async throws
}

protocol DebateWriter: Sendable {
    func speak(_ brief: ParliamentaryBrief) async throws -> String
}

struct ConveneParliament: Sendable {
    let clerk: any ParliamentaryClerk
    let writer: any DebateWriter
    var now: @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 }

    func run() async throws -> Bool {
        let day = Sitting(at: now()).id
        for _ in ParliamentaryTurn.allCases {
            try Task.checkCancellation()
            guard let call = try await clerk.reserve(day: day, at: now()) else { return false }
            let line = try await writer.speak(call.brief)
            try ParliamentaryDebate.validate(line, after: call.previous[...])
            try await clerk.file(line, for: call, at: now())
            if call.turn == .adjournment { return true }
        }
        return false
    }
}
