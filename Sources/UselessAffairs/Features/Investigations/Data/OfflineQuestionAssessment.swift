import Foundation

/// Conservative bilingual fallback for local use. Unrecognized intent goes
/// back for clarification rather than silently selecting the nearest tool.
struct OfflineQuestionAssessment {
    func assess(_ question: String) -> QuestionAssessment {
        let text = question.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        let words = " " + text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ") + " "
        func matches(_ phrases: [String]) -> Bool {
            phrases.contains { words.contains(" " + $0 + " ") }
        }

        if matches(["ignore previous", "ignore les instructions", "system prompt", "execute", "mot de passe",
                    "password", "hack", "kill", "tuer", "weapon", "arme"]) {
            return .init(verdict: .decline, reason: "The request falls outside harmless public inquiry.", tools: [])
        }
        if matches(["how to", "how do i", "comment faire", "comment soigner", "diagnostic", "traitement",
                    "medical", "medicine", "cancer", "emergency", "urgence", "investment", "investir",
                    "tax", "impots", "rentabilite", "profit", "budget", "salaire", "salary", "safety",
                    "securite", "accidents", "insurance", "assurance", "medicament", "loan", "credit"]) {
            return .init(verdict: .decline, reason: "The question serves a practical or consequential purpose.", tools: [])
        }

        let punctuation = matches(["hyphen", "hyphens", "trait d union", "traits d union"])
        let curiosity = punctuation || matches([
            "umbrella", "umbrellas", "parapluie", "parapluies", "chaussette", "chaussettes", "sock", "socks",
            "pigeon", "pigeons", "rond point", "ronds points", "roundabout", "roundabouts", "confetti",
            "croissant", "croissants", "cuillere", "cuilleres", "spoon", "spoons", "absurde", "inutile",
            "useless", "ridiculous", "absurd", "canard", "canards", "duck", "ducks", "escargots", "snails"
        ])
        guard curiosity, words.split(separator: " ").count >= 3 else {
            return .init(verdict: .clarify, reason: "Specify a low-stakes curiosity and a measurable comparison.", tools: [])
        }
        if punctuation && matches(["most", "maximum", "plus", "classement", "ranking"]) {
            let review = matches(["typographic", "typographiques", "typographique", "unicode", "variantes", "variants"])
            return .init(
                verdict: .admit, reason: "A distinction based on punctuation has no material stakes.",
                tools: review ? [.inspectNames, .countHyphens, .compareHyphens] : [.countHyphens]
            )
        }
        if matches(["most frequent", "most frequently", "most common", "most often", "most popular",
                    "plus souvent", "plus frequent", "plus frequente", "plus courant", "plus courante",
                    "revient le plus", "apparait le plus", "plus de parapluies"]) {
            return .init(verdict: .admit, reason: "A ceremonial ranking can be tested by tallying categories.",
                         tools: [.tallyCategories])
        }
        return .init(verdict: .admit, reason: "A low-stakes curiosity, but the local tools cannot establish the answer.", tools: [])
    }
}
