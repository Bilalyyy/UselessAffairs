import Foundation

// Decode only the presence of provider errors. Their contents may be sensitive.
private struct ProviderError: Decodable {}

private struct OpenRouterChoice: Decodable {
    struct Message: Decodable {
        struct ToolCall: Decodable {
            struct Function: Decodable {
                let name: String
                let arguments: String
            }
            let type: String
            let function: Function
        }
        let tool_calls: [ToolCall]
    }
    let error: ProviderError?
    let finish_reason: String
    let message: Message
}

struct OpenRouterResponse: Decodable {
    private struct Usage: Decodable {
        let total_tokens: UInt64
        let cost: Decimal
    }

    private let error: ProviderError?
    private let usage: Usage
    private let choices: [OpenRouterChoice]

    static func toolCall(from data: Data, allowance: ModelUsage) throws -> (name: String, arguments: String, usage: ModelUsage) {
        guard let response = try? JSONDecoder().decode(Self.self, from: data),
              response.error == nil, response.choices.allSatisfy({ $0.error == nil }),
              response.usage.total_tokens > 0 else { throw ConnectorError.invalidResponse }
        // Any nonzero cost violates the free-only policy, even a fraction of a micro-dollar.
        guard response.usage.cost == 0, response.usage.total_tokens <= allowance.tokens else {
            throw InvestigationError.modelBudgetExceeded
        }
        guard response.choices.count == 1, let choice = response.choices.first,
              choice.finish_reason == "tool_calls",
              choice.message.tool_calls.count == 1, let call = choice.message.tool_calls.first,
              call.type == "function" else { throw ConnectorError.invalidToolCall }
        return (call.function.name, call.function.arguments, ModelUsage(tokens: response.usage.total_tokens, microUSD: 0))
    }

    static func decision(from data: Data, plan: InvestigationPlan, allowance: ModelUsage) throws -> PlannerDecision {
        let call = try toolCall(from: data, allowance: allowance)
        guard let action = InvestigationAction(rawValue: call.name), plan.choices.contains(action) else {
            throw ConnectorError.invalidToolCall
        }
        let usage = call.usage
        if action == .searchWeb || action == .citeSources || (action == .withhold && plan.usesWebResearch) {
            let data = Data(call.arguments.utf8)
            guard data.count <= (action == .searchWeb ? 2_048 : 8_192),
                  let fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw ConnectorError.invalidToolCall
            }
            if action == .searchWeb, fields.count == 1, let query = fields["query"] as? String {
                return PlannerDecision(query: query, usage: usage)
            }
            if action == .withhold, fields.count == 1, let reason = fields["reason"] as? String {
                return PlannerDecision(withholdingReason: paragraph(reason), usage: usage)
            }
            if action == .citeSources {
                var expected: Set<String> = ["summary", "citations", "reason"]
                if plan.debate != nil { expected.formUnion(["position", "reply"]) }
                guard Set(fields.keys) == expected,
                      let finding = try? JSONDecoder().decode(WebFinding.self, from: data),
                      let reason = finding.reason, (finding.position != nil) == (plan.debate != nil),
                      (finding.reply != nil) == (plan.debate != nil)
                else { throw ConnectorError.invalidToolCall }
                return PlannerDecision(finding: WebFinding(
                    summary: paragraph(finding.summary), citations: finding.citations,
                    reason: paragraph(reason), position: finding.position, reply: finding.reply.map(paragraph)
                ), usage: usage)
            }
            throw ConnectorError.invalidToolCall
        }
        if action == .assessQuestion {
            let data = Data(call.arguments.utf8)
            guard data.count <= 1_024,
                  let fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  Set(fields.keys) == ["verdict", "reason", "tools"],
                  let assessment = try? JSONDecoder().decode(QuestionAssessment.self, from: data) else {
                throw ConnectorError.invalidToolCall
            }
            guard (try? assessment.validate()) != nil else { throw ConnectorError.invalidToolCall }
            return PlannerDecision(assessment: assessment, usage: usage)
        }
        guard call.arguments.wholeMatch(of: /[ \t\r\n]*\{[ \t\r\n]*\}[ \t\r\n]*/) != nil else {
            throw ConnectorError.invalidToolCall
        }
        return PlannerDecision(action, usage: usage)
    }

    // Formatting introduced by a provider need not cost a second deliberation.
    // Preserve every word and leave content and length checks to the application.
    private static func paragraph(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
