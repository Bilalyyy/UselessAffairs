extension Investigation {
    static let sample = Investigation(
        id: "municipal-hyphens-sample-v1",
        question: "Which sample municipality names contain the most hyphens?",
        source: "Synthetic municipality names, sample 1",
        observations: ["Northmere", "West-on-Alder", "East-Fen", "Upper-Ash-Vale"],
        method: .hyphens
    )

    static let disputedSample = Investigation(
        id: "municipal-hyphens-review-v1",
        question: "Does the title still stand when typographic hyphens are included?",
        source: "Synthetic municipality names, disputed spelling sample",
        observations: ["West-on-Alder", "Upper-Ash-Vale", "Saint\u{2010}Jean\u{2011}sur\u{2010}Mer"],
        method: .hyphens, objection: .excludedTypographicHyphens
    )

    static let umbrellas = Investigation(
        id: "unclaimed-umbrellas-v1",
        question: "On which weekday are the most umbrellas surrendered to the lost property office?",
        source: "Synthetic lost property register, one entry per umbrella",
        observations: ["Monday", "Thursday", "Tuesday", "Thursday", "Monday", "Thursday"],
        method: .frequency
    )
}
