/// Count input and output tokens together. Integer millionths of a US dollar
/// avoid floating-point rounding when debiting a case across multiple runs.
struct ModelUsage: Codable, Equatable, Sendable {
    let tokens: UInt64
    let microUSD: UInt64

    static let zero = ModelUsage(tokens: 0, microUSD: 0)

    func reserving(_ amount: Self, within ceiling: Self) throws -> Self {
        let available = try ceiling.subtracting(self)
        guard amount.tokens <= available.tokens, amount.microUSD <= available.microUSD else {
            throw InvestigationError.modelBudgetExceeded
        }
        // Both sums fit because we checked the remaining capacity first.
        return Self(tokens: tokens + amount.tokens, microUSD: microUSD + amount.microUSD)
    }

    /// Check the full closing procedure without charging future calls.
    func canReserve(_ calls: Int, at allowance: Self, within ceiling: Self) -> Bool {
        var projected = self
        for _ in 0..<calls {
            guard let next = try? projected.reserving(allowance, within: ceiling) else { return false }
            projected = next
        }
        return true
    }

    func subtracting(_ amount: Self) throws -> Self {
        guard amount.tokens <= tokens, amount.microUSD <= microUSD else {
            throw InvestigationError.modelBudgetExceeded
        }
        return Self(tokens: tokens - amount.tokens, microUSD: microUSD - amount.microUSD)
    }
}

struct InvestigationLimits: Sendable {
    var maximumExecutionDuration: Duration = .seconds(900)
    var maximumPlannerDuration: Duration = .seconds(300)
    var maximumSteps = 4
    var maximumToolCalls = 3
    var maximumModelUsage: ModelUsage = .zero
}

/// Refresh immediately before each decision. Model adapters must include
/// the policy and current allowances in their request and enforce the call cap.
struct InvestigationBudget: Sendable {
    let policy = "Limits are ceilings, never targets. Avoid redundant work and finish within budget."

    let limits: InvestigationLimits
    let remainingExecutionDuration: Duration
    let remainingSteps: Int
    let remainingToolCalls: Int
    let remainingModelUsage: ModelUsage
    var searchCredits: Int = ResearchBudget.maximumCredits

    var maximumCallDuration: Duration {
        min(limits.maximumPlannerDuration, remainingExecutionDuration)
    }
}
