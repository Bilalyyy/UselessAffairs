/// Stable identities. Office is drawn afresh for each sitting, independently of temperament.
enum Parliamentarian: String, CaseIterable, Codable, Sendable {
    case whitmore = "Sir Reginald Whitmore"
    case pritchard = "Eleanor Pritchard"
    case pennington = "Arthur Pennington"
    case holloway = "Margaret Holloway"
    case blackwell = "Edmund Blackwell"
    case ashford = "Beatrice Ashford"
    case fairchild = "Winston Fairchild"
    case langley = "Victoria Langley"
    case finch = "Harold Finch"
    case beckett = "Florence Beckett"

    var temperament: String {
        switch self {
        case .whitmore: "Speak with reverence for inherited customs. Consider the indignity this would inflict on our ancestors."
        case .pritchard: "Examine the smallest formality and insist on the exact order in which it must occur."
        case .pennington: "Reduce the dispute to a count, a ratio or a unit of measurement. Scrutinise the denominator."
        case .holloway: "Trace one small concession to an alarming consequence for an entire public service."
        case .blackwell: "Take an ordinary word literally and test its meaning against a troublesome borderline case."
        case .ashford: "Follow the smallest incidental expense to the unfortunate office that would have to pay it."
        case .fairchild: "Speak for the ordinary citizen. Translate grand principles into a grievance at the kitchen table."
        case .langley: "Entrust the smallest practical difficulty to an exquisitely specific administrative mechanism."
        case .finch: "Fear the precedent. Identify the next, less deserving claimant who will demand identical treatment."
        case .beckett: "Treat this minor anomaly as the decisive reason to reorganise an entire institution."
        }
    }
}

struct ParliamentaryCast: Codable, Equatable, Sendable {
    let motion: Parliamentarian
    let opposition: Parliamentarian
    let speaker: Parliamentarian

    static func draw() -> Self {
        let members = Parliamentarian.allCases.shuffled()
        return Self(motion: members[0], opposition: members[1], speaker: members[2])
    }

    var isValid: Bool { Set([motion, opposition, speaker]).count == 3 }

    func member(for turn: ParliamentaryTurn) -> Parliamentarian {
        switch turn {
        case .motion, .reply: motion
        case .opposition, .rebuttal: opposition
        case .adjournment: speaker
        }
    }
}
