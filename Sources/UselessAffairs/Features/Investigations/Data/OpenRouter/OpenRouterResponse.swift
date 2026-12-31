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
    let finishReason: String
    let message: Message?

    private enum CodingKeys: String, CodingKey {
        case error, finish_reason, message
    }

    init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        error = try fields.decodeIfPresent(ProviderError.self, forKey: .error)
        finishReason = try fields.decode(String.self, forKey: .finish_reason)
        // A length stop may leave a partial tool object. Discard it so the
        // caller can check usage and report the actual cause of the interruption.
        message = finishReason == "tool_calls" ? try fields.decode(Message.self, forKey: .message) : nil
    }
}

struct OpenRouterResponse: Decodable {
    private struct Ruling: Decodable {
        let summary: String
        let citations: [Int]
        let reason: String
        let position: BlindDebate.Choice?
        let reply: String?
    }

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
        guard response.choices.count == 1, let choice = response.choices.first else {
            throw ConnectorError.invalidToolCall
        }
        if choice.finishReason == "length" { throw ConnectorError.outputLimitReached }
        guard let calls = choice.message?.tool_calls,
              calls.count == 1, let call = calls.first,
              call.type == "function" else { throw ConnectorError.invalidToolCall }
        return (call.function.name, call.function.arguments, ModelUsage(tokens: response.usage.total_tokens, microUSD: 0))
    }

    static func decision(from data: Data, plan: InvestigationPlan, allowance: ModelUsage) throws -> PlannerDecision {
        let call = try toolCall(from: data, allowance: allowance)
        guard let action = plan.choices.first(where: { $0.openRouterName(in: plan) == call.name }) else {
            throw ConnectorError.invalidToolCall
        }
        let usage = call.usage
        if action == .searchWeb || action == .prepareDebate || action == .citeSources
            || (action == .withhold && plan.usesWebResearch) {
            let data = Data(call.arguments.utf8)
            // Allow multibyte text in both arguments and both explanatory paragraphs.
            let byteLimit = switch action {
            case .searchWeb: 2_048
            case .citeSources where plan.isDebate: 16_384
            default: 8_192
            }
            guard data.count <= byteLimit,
                  let fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw ConnectorError.invalidToolCall
            }
            if action == .searchWeb, fields.count == 1, let query = fields["query"] as? String {
                return PlannerDecision(query: query, usage: usage)
            }
            if action == .withhold, fields.count == 1, let reason = fields["reason"] as? String {
                return PlannerDecision(withholdingReason: paragraph(reason), usage: usage)
            }
            if action == .prepareDebate, fields.count == 2,
               let thesis = fields["thesis"] as? String, let antithesis = fields["antithesis"] as? String {
                return PlannerDecision(
                    arguments: Debate(thesis: brief(thesis), antithesis: brief(antithesis)), usage: usage
                )
            }
            if action == .citeSources {
                var expected: Set<String> = ["summary", "citations", "reason"]
                if plan.isDebate { expected.formUnion(["position", "reply"]) }
                guard Set(fields.keys) == expected,
                      let finding = try? JSONDecoder().decode(Ruling.self, from: data),
                      (finding.reply != nil) == plan.isDebate else { throw ConnectorError.invalidToolCall }
                let position: Debate.Position?
                if plan.isDebate {
                    guard let debate = plan.debate, let choice = finding.position, plan.positions.contains(choice) else {
                        throw ConnectorError.invalidToolCall
                    }
                    position = debate.resolve(choice)
                } else {
                    position = nil
                }
                func publicParagraph(_ value: String) -> String {
                    let text = paragraph(value)
                    return plan.debate?.publicText(text) ?? text
                }
                return PlannerDecision(finding: WebFinding(
                    summary: publicParagraph(finding.summary), citations: finding.citations,
                    reason: publicParagraph(finding.reason), position: position,
                    reply: finding.reply.map(publicParagraph)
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

    // Remove explicit side headings before checking for duplicate arguments
    // and before either text can enter the minister's anonymous reading.
    private static func brief(_ text: String) -> String {
        let heading = /^(?:the )?(?:motion|opposition|thesis|antithesis|position [ab])\s*[:–—-]\s*/.ignoresCase()
        return paragraph(text).replacing(heading, with: "")
    }

    // Formatting introduced by a provider need not cost a second deliberation.
    // Preserve every word and leave content and length checks to the application.
    private static func paragraph(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
