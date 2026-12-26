extension InvestigationReport {
    var findings: [String] {
        var lines: [String] = []
        for step in progress.steps {
            switch step {
            case .assessed(let assessment, _):
                lines.append("Mandate decision: \(assessment.verdict.rawValue). \(assessment.reason)")
                if !assessment.tools.isEmpty {
                    let sequence = assessment.tools.map(\.rawValue).joined(separator: " → ")
                    lines.append("Proposed plan: \(sequence) → review evidence")
                }
            case .inspected(let count):
                lines.append("Names containing typographic hyphens: \(count)")
            case .counted(let result):
                lines.append("Maximum ASCII hyphens: \(result.maximum) — \(result.leaders.joined(separator: ", "))")
            case .compared(let result):
                lines.append("Including typographic hyphens: \(result.maximum) — \(result.leaders.joined(separator: ", "))")
            case .tallied(let result):
                lines.append("Most frequent: \(result.leaders.joined(separator: ", ")) (\(result.maximum) of \(investigation.observations.count))")
            case .withheld:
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
