extension Investigation {
    /// A live stopping rule, never a reason to invalidate an existing journal.
    /// Allow one independent follow-up even when the first lead is empty.
    func shouldCloseResearch(after progress: InvestigationProgress) -> Bool {
        guard isDebate, let assessment = progress.assessment, assessment.usesWeb,
              case .received(let receipt) = progress.steps.last else { return false }

        // Earlier elections imported a screening receipt. It is evidence, but
        // it does not count as one of the investigator's own searches.
        let searches = progress.queries.dropFirst(assessment.evidenceGap == nil ? 1 : 0)
        guard searches.count >= 2, let latest = searches.last else { return false }
        guard let receipt else { return true }
        // Compare at most two candidate URLs, including against screening evidence.
        var unseen = Set(receipt.sources.map(\.url))
        for case .received(let previous?) in progress.steps.dropLast() {
            unseen.subtract(previous.sources.map(\.url))
        }
        guard !unseen.isEmpty else { return true }
        return InvestigationProgress.revisitsLead(latest, among: searches.dropLast())
    }
}

extension InvestigationProgress {
    // Only new proposals are subject to this heuristic. Earlier journals may
    // contain reordered searches and must still replay through publication.
    func repeatsResearch(_ query: String) -> Bool {
        let terms = Self.searchTerms(query)
        // With directions or negation, reversing two names can reverse the
        // question. Leave these to the order-sensitive check used for replay.
        guard terms.count >= 4, terms.isDisjoint(with: Self.orderSensitiveTerms) else { return false }
        return priorQueries.contains { Self.searchTerms($0) == terms }
    }

    // Similarity is only a signal to stop AFTER reading the follow-up. Keep
    // its sources and let the same planner rule without an incident or retry.
    fileprivate static func revisitsLead(_ query: String, among previous: ArraySlice<String>) -> Bool {
        let terms = searchTerms(query)
        guard terms.count >= 6, terms.isDisjoint(with: orderSensitiveTerms) else { return false }
        return previous.contains { earlier in
            let other = searchTerms(earlier)
            guard other.count >= 6, other.isDisjoint(with: orderSensitiveTerms) else { return false }
            let shared = terms.intersection(other).count
            // Require at least six common terms covering 75% of both queries.
            // A different date or quantity can change the answer.
            guard shared >= 6, shared * 4 >= 3 * max(terms.count, other.count) else { return false }
            return !terms.symmetricDifference(other).contains { $0.contains(where: \.isNumber) }
        }
    }

    private static let orderSensitiveTerms: Set<Substring> = [
        "from", "to", "into", "before", "after", "above", "below", "over", "under", "than", "against",
        "no", "not", "never", "without"
    ]

    private static func searchTerms(_ query: String) -> Set<Substring> {
        let words = query.lowercased().split { $0.isWhitespace || $0.isPunctuation }
        return Set(words.compactMap { word in
            if ["a", "an", "the", "during"].contains(word) { return nil }
            // Treat simple English plural variants alike, preserving numbers and negations.
            if word.count > 4, word.hasSuffix("s"), !word.hasSuffix("ss"),
               !word.hasSuffix("us"), !word.hasSuffix("is"), word.allSatisfy(\.isLetter) {
                return word.dropLast()
            }
            return word
        })
    }
}
