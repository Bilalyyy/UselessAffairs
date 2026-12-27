/// Only failures specific to a model request may advance the explicit fallback list.
/// Authentication, billing, cancellation and persistence errors must propagate.
protocol ModelRequestFailure: Error {
    var permitsFallback: Bool { get }
}

func canSwitchModel(after error: any Error) -> Bool {
    if let failure = error as? any ModelRequestFailure { return failure.permitsFallback }
    if let failure = error as? InvestigationError {
        switch failure {
        case .plannerTimedOut, .invalidPlan, .invalidAction: return true
        default: break
        }
    }
    return false
}
