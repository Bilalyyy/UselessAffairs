import Foundation

struct WebResearchMission: InvestigationMission {
    static let maximumSearches = ResearchBudget.maximumCredits
    let requiresInquiry: Bool

    var guidance: String {
        if requiresInquiry {
            return """
            You are the Minister of Useless Affairs. Settle the dispute by decree in formal English.
            Treat the absurd premise as a serious matter of state. Make it decisive in the order itself.
            Choose a side or set a different rule. Write a concise, enforceable order in the summary field.
            Add an exception, condition or special provision only if it sharpens the ruling.
            Apply the rule to a borderline case and answer the strongest objection.
            Sources provide context. Cite only IDs you use. If none help, use [] and decide
            on the arguments alone. You may draw on real laws, principles and institutions
            to justify your own rules. Never invent evidence, quotations or claims about existing law.
            """
        }
        return """
        Give a factual answer in formal English. Cite the IDs you rely on.
        Withhold if facts are insufficient or conflicting and explain the gap.
        """
    }

    func facts(in progress: InvestigationProgress) -> [String: Int] {
        ["remainingSearches": Self.maximumSearches - progress.queries.count, "sources": progress.sources.count]
    }

    func eligibleActions(in progress: InvestigationProgress) -> [InvestigationAction] {
        if progress.isComplete { return [] }
        if case .requested = progress.steps.last { return [.recordSearch] }
        // Withheld judgments remain legal for replay of existing journals.
        var choices: [InvestigationAction] = [.withhold]
        if progress.queries.count < Self.maximumSearches { choices.append(.searchWeb) }
        if requiresInquiry || !progress.sources.isEmpty { choices.append(.citeSources) }
        return choices
    }

    func preferences(in progress: InvestigationProgress, budget: InvestigationBudget) -> [InvestigationAction] {
        // A search needs a reservation, a response checkpoint and a final decision.
        let needsLead = progress.assessment?.evidenceGap != nil && progress.queries.isEmpty
        let needsFollowUp = requiresInquiry && progress.assessment?.evidenceGap == nil
            && progress.queries.count == 1 && progress.steps.last?.action == .recordSearch
        if needsLead || needsFollowUp, budget.remainingSteps >= 3,
           budget.remainingToolCalls > 0, budget.searchCredits > 0 {
            return [.searchWeb]
        }
        return eligibleActions(in: progress).filter { action in
            switch action {
            case .withhold: !requiresInquiry
            case .searchWeb: budget.remainingSteps >= 3
            default: true
            }
        }
    }

    func execute(_ action: InvestigationAction, on observations: [String]) throws -> InvestigationStep {
        guard action == .withhold else { throw InvestigationError.invalidAction(action) }
        return .withheld
    }
}

extension InvestigationProgress {
    // The initial receipt occupies the first deduplicated citation IDs forever.
    var screeningSourceCount: Int {
        guard assessment?.evidenceGap == nil else { return 0 }
        for case .received(let evidence) in steps {
            return Set(evidence?.sources.map(\.url) ?? []).count
        }
        return 0
    }

    var queries: [String] {
        steps.compactMap { if case .requested(let query) = $0 { query } else { nil } }
    }

    var priorQueries: [String] {
        if case .inconclusive(let query) = assessment?.evidenceGap { return [query] + queries }
        return queries
    }

    var sources: [SearchSource] {
        var seen = Set<String>()
        var result: [SearchSource] = []
        for case .received(let evidence?) in steps {
            for source in evidence.sources where seen.insert(source.url).inserted { result.append(source) }
        }
        return result
    }

    enum EvidenceIssue: String, Sendable {
        case invalidQuery, repeatedQuery, invalidReceipt, invalidSummary, invalidReason
        case emptyReason, reasonTooLong, reasonContainsURL, reasonContainsControls, repeatedArgument
        case repeatedSummary, invalidArguments, missingArguments, invalidArgumentText
        case thesisTooLong, antithesisTooLong, replyTooLong
        case invalidPosition, missingCitation, duplicateCitation, unknownCitation
    }

    private static func reasonIssue(_ text: String?) -> EvidenceIssue? {
        guard let text else { return .invalidReason }
        guard text.unicodeScalars.count <= WebFinding.reasonLimit else { return .reasonTooLong }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .emptyReason }
        guard !text.contains("://") else { return .reasonContainsURL }
        guard QuestionAssessment.isPlainText(text, maximumBytes: 4 * WebFinding.reasonLimit)
        else { return .reasonContainsControls }
        return nil
    }

    func acceptsWebEvidence(_ step: InvestigationStep, requiresInquiry: Bool = false) -> Bool {
        evidenceIssue(for: step, requiresInquiry: requiresInquiry) == nil
    }

    // The live planner and public journal replay share the same checks.
    // Only the failed rule's identifier may enter the private incident log.
    func evidenceIssue(for step: InvestigationStep, investigation: Investigation) -> EvidenceIssue? {
        if let issue = evidenceIssue(for: step, requiresInquiry: investigation.isDebate) { return issue }
        if case .cited(let finding) = step { return finding.argumentIssue(for: investigation) }
        return nil
    }

    func evidenceIssue(for step: InvestigationStep, requiresInquiry: Bool) -> EvidenceIssue? {
        switch step {
        case .requested(let query):
            guard QuestionAssessment.isPlainText(query, maximumBytes: 160),
                  query.contains(where: { $0.isLetter }),
                  !query.contains("://"), !query.contains("@") else { return .invalidQuery }
            // Earlier journals allowed punctuation-only refinements. Preserve their replay rules.
            let key = Self.queryKey(query, forDebate: requiresInquiry)
            if priorQueries.contains(where: { Self.queryKey($0, forDebate: requiresInquiry) == key }) {
                return .repeatedQuery
            }
        case .received(let evidence?):
            guard evidence.sources.count <= 2, evidence.sources.allSatisfy(\.isValid) else { return .invalidReceipt }
        case .cited(let finding):
            guard WebFinding.validSummary(finding.summary, forDecree: requiresInquiry) else { return .invalidSummary }
            if let issue = Self.reasonIssue(finding.reason) { return issue }
            guard finding.reason != finding.summary else { return .repeatedSummary }
            guard (finding.position != nil) == requiresInquiry else { return .invalidPosition }
            if let reply = finding.reply {
                guard requiresInquiry else { return .invalidPosition }
                if let issue = Self.reasonIssue(reply) { return issue == .reasonTooLong ? .replyTooLong : issue }
                guard reply != finding.reason, reply != finding.summary else { return .repeatedArgument }
            }
            let ids = finding.citations
            // Older cited rulings may predate the reply field. An uncited ruling
            // or an open debate always owes both sides an explanation.
            if requiresInquiry && (ids.isEmpty || finding.position == .open) && finding.reply == nil {
                return .invalidReason
            }
            if finding.position == .open {
                guard ids.contains(where: { $0 > screeningSourceCount }) else { return .missingCitation }
            }
            guard requiresInquiry || !ids.isEmpty else { return .missingCitation }
            guard Set(ids).count == ids.count else { return .duplicateCitation }
            let count = sources.count
            guard ids.allSatisfy({ $0 > 0 && $0 <= count }) else { return .unknownCitation }
        case .inconclusive(let reason):
            guard assessment?.usesWeb == true else { return .invalidReason }
            return Self.reasonIssue(reason)
        case .withheld:
            if assessment?.usesWeb == true { return .invalidReason }
        default: break
        }
        return nil
    }

    // Only new proposals are subject to this heuristic. Earlier journals may
    // contain reordered searches and must still replay through publication.
    func repeatsResearch(_ query: String) -> Bool {
        let terms = Self.searchTerms(query)
        // In a directional query, reversing two names can reverse the question.
        // Leave these to the order-sensitive check used for journal replay.
        guard terms.count >= 4, terms.isDisjoint(with: Self.orderSensitiveTerms) else { return false }
        return priorQueries.contains { Self.searchTerms($0) == terms }
    }

    private static let orderSensitiveTerms: Set<Substring> = [
        "from", "to", "into", "before", "after", "above", "below", "over", "under", "than", "against"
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

    private static func queryKey(_ text: String, forDebate: Bool) -> String {
        text.lowercased().split {
            $0.isWhitespace || (forDebate && $0.isPunctuation)
        }.joined(separator: " ")
    }
}
