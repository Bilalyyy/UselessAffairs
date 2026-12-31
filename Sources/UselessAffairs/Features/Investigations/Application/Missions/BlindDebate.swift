/// The draw is part of the checkpoint. A retry hears the same case in the
/// same order. Only the anonymous pair crosses the provider boundary.
struct BlindDebate: Codable, Equatable, Sendable {
    enum Choice: String, Decodable, CaseIterable, Sendable {
        case a = "A", b = "B", alternative, open
    }

    let arguments: Debate
    private let motionFirst: Bool
    let allowsAbstention: Bool

    init(arguments: Debate, motionFirst: Bool = .random(), allowsAbstention: Bool = false) {
        self.arguments = arguments
        self.motionFirst = motionFirst
        self.allowsAbstention = allowsAbstention
    }

    var positions: [String: String] {
        ["A": motionFirst ? arguments.thesis : arguments.antithesis,
         "B": motionFirst ? arguments.antithesis : arguments.thesis]
    }

    // A letter alone can be part of the subject. Match explicit references
    // and preserve ordinary phrases such as "position a chair".
    private static var label: Regex<(Substring, Substring)> {
        /\b(?i:(?:the\s+)?(?:position|argument|brief|option))[\s:–—-]+([AB](?!\w)|["'“‘][AB]["'”’]|\([AB]\))/
    }

    static func containsLabel(_ text: String) -> Bool {
        text.contains(label)
    }

    /// Resolve both sides from the original draw, independently of the verdict.
    /// This also works when the Minister adopts an alternative order.
    func publicText(_ text: String) -> String {
        text.replacing(Self.label) { match in
            let side = resolve(match.1.contains("A") ? .a : .b)
            let name = side == .thesis ? "motion" : "opposition"
            let prefix = text[..<match.range.lowerBound].last { !$0.isWhitespace }
            let article = (prefix.map { ".!?".contains($0) } ?? true) ? "The" : "the"
            return "\(article) \(name)"
        }
    }

    func resolve(_ choice: Choice) -> Debate.Position {
        switch choice {
        case .a: motionFirst ? .thesis : .antithesis
        case .b: motionFirst ? .antithesis : .thesis
        case .alternative: .alternative
        case .open: .open
        }
    }
}
