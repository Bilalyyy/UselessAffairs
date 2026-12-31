import Foundation

enum WebResearchMission: InvestigationMission {
    case factual, briefing, deliberation

    static let maximumSearches = ResearchBudget.maximumCredits
    var closingCalls: Int { self == .briefing ? 2 : 1 }
    private var closingAction: InvestigationAction { self == .briefing ? .prepareDebate : .citeSources }

    var guidance: String {
        switch self {
        case .briefing:
            """
            You are the Clerk of Useless Affairs. Prepare two equally persuasive, self-contained briefs in formal English.
            Defend incompatible outcomes for the same circumstances. Take the absurd premise seriously.
            Give each a concrete reason. Omit labels, cross-references, recommendations and any verdict.
            Never invent evidence. If sources are unhelpful, argue from the premise alone.
            """
        case .deliberation:
            """
            You are the Minister of Useless Affairs. Rule in formal English.
            Treat the absurd premise as a serious matter of state. If evidence contradicts it, rule on the discrepancy.
            Weigh the anonymous positions on merit. Their order is random. Use A or B only in the private position field.
            Choose alternative for a distinct rule. Write for readers who see neither letter.
            State the outcome in a concise, enforceable order. In reason and reply, name the claims by their substance
            and answer the strongest objection.
            Add a special provision only if it sharpens the ruling.
            List every source you rely on by ID in citations. If none help, use [] and decide on the arguments alone.
            You may draw on real laws, principles and institutions. Never invent evidence, quotations or claims about existing law.
            Justify your decision using impeccable logic based on a completely stupid and unexpected premise. \
            Defend it with absolute seriousness.
            """
        case .factual:
            """
            Give a factual answer in formal English. Cite the IDs you rely on.
            Withhold if facts are insufficient or conflicting and explain the gap.
            """
        }
    }

    func facts(in progress: InvestigationProgress) -> [String: Int] {
        ["remainingSearches": Self.maximumSearches - progress.queries.count, "sources": progress.sources.count]
    }

    func eligibleActions(in progress: InvestigationProgress) -> [InvestigationAction] {
        if progress.isComplete { return [] }
        if case .requested = progress.steps.last { return [.recordSearch] }
        if progress.preparedDebate != nil { return [.citeSources] }
        // Withheld judgments remain legal for replay of existing journals.
        var choices: [InvestigationAction] = [.withhold]
        if progress.queries.count < Self.maximumSearches { choices.append(.searchWeb) }
        if self != .factual || !progress.sources.isEmpty { choices.append(closingAction) }
        return choices
    }

    func preferences(in progress: InvestigationProgress, budget: InvestigationBudget) -> [InvestigationAction] {
        if progress.preparedDebate != nil { return [.citeSources] }
        // A search takes two steps. Leave room for both briefs and ruling.
        let needsLead = progress.assessment?.evidenceGap != nil && progress.queries.isEmpty
        let needsFollowUp = self != .factual && progress.assessment?.evidenceGap == nil
            && progress.queries.count == 1 && progress.steps.last?.action == .recordSearch
        if needsLead || needsFollowUp, budget.remainingSteps >= 2 + closingCalls,
           budget.remainingToolCalls > 0, budget.searchCredits > 0 {
            return [.searchWeb]
        }
        // After the first lead, prefer closing research over buying another search.
        if self != .factual { return [closingAction, .searchWeb] }
        return eligibleActions(in: progress)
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
        case privateLabel, invalidPosition, missingCitation, duplicateCitation, unknownCitation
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
        if case .debated(let hearing) = step {
            guard investigation.webMission(after: self) == .briefing else { return .invalidArguments }
            let briefs = hearing.arguments
            guard !BlindDebate.containsLabel(briefs.thesis), !BlindDebate.containsLabel(briefs.antithesis) else {
                return .privateLabel
            }
            return briefs.issue(for: investigation.question)
        }
        if case .cited(let finding) = step {
            // Earlier inline rulings must still replay under their original rules.
            if let hearing = preparedDebate {
                let paragraphs = [finding.summary, finding.reason, finding.reply].compactMap { $0 }
                if paragraphs.contains(where: BlindDebate.containsLabel) { return .privateLabel }
                if finding.position == .open && !hearing.allowsAbstention { return .invalidPosition }
            }
            return finding.argumentIssue(for: investigation, prepared: preparedDebate?.arguments)
        }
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

    private static func queryKey(_ text: String, forDebate: Bool) -> String {
        text.lowercased().split {
            $0.isWhitespace || (forDebate && $0.isPunctuation)
        }.joined(separator: " ")
    }
}
