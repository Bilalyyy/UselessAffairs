extension InvestigationReport {
    var findings: [String] {
        var lines: [String] = []
        if let debate = investigation.debate ?? progress.preparedDebate?.arguments {
            lines.append("Thesis: \(debate.thesis)")
            lines.append("Antithesis: \(debate.antithesis)")
        }
        for step in progress.steps {
            switch step {
            case .assessed(let assessment, _):
                lines.append("Mandate decision: \(assessment.verdict.rawValue). \(assessment.reason)")
                if !assessment.tools.isEmpty {
                    let sequence = assessment.tools.map(\.rawValue).joined(separator: " → ")
                    lines.append("Proposed plan: \(sequence) → review evidence")
                }
            case .requested(let query):
                lines.append("Research query: \(query)")
            case .received(let evidence):
                if let evidence {
                    lines.append("Retrieved \(evidence.sources.count) sources at \(evidence.retrievedAt).")
                } else {
                    lines.append("Search outcome unknown. The request was not repeated.")
                }
            case .debated: break
            case .cited(let finding):
                if let debate = finding.arguments {
                    lines.append("Thesis: \(debate.thesis)")
                    lines.append("Antithesis: \(debate.antithesis)")
                }
                if let position = finding.position {
                    lines.append("Conclusion (\(position.rawValue)): \(finding.summary)")
                } else {
                    lines.append("Provisional finding: \(finding.summary)")
                }
                if let reason = finding.reason { lines.append("Reasons: \(reason)") }
                if let reply = finding.reply { lines.append("Response to the objection: \(reply)") }
                let sources = progress.sources
                for id in finding.citations where id > 0 && id <= sources.count {
                    lines.append("[\(id)] \(sources[id - 1].url)")
                }
            case .inspected(let count):
                lines.append("Names containing typographic hyphens: \(count)")
            case .counted(let result):
                lines.append("Maximum ASCII hyphens: \(result.maximum) — \(result.leaders.joined(separator: ", "))")
            case .compared(let result):
                lines.append("Including typographic hyphens: \(result.maximum) — \(result.leaders.joined(separator: ", "))")
            case .tallied(let result):
                lines.append("Most frequent: \(result.leaders.joined(separator: ", ")) (\(result.maximum) of \(investigation.observations.count))")
            case .inconclusive(let reason):
                lines.append("Finding withheld. \(reason)")
            case .withheld:
                if progress.assessment?.usesWeb == true {
                    lines.append("Finding withheld. Public evidence was insufficient.")
                    continue
                }
                lines.append(progress.leadersChanged == true
                    ? "Title withheld. The choice of counting rule changes the leaders."
                    : "Title withheld. The effect of typographic hyphens remains unresolved.")
            case .concluded:
                lines.append("Finding confirmed for this sample.")
            }
        }
        return lines
    }
}
