import Foundation

/// A wake needs the most recent deadline, never the ballot signing key.
protocol DailyBallots: Sendable {
    func latestPoll() async throws -> Consultation?
    func openToday(day: Int, policy: ConsultationPolicy) async throws -> Consultation
}

struct RunDailyCycle: Sendable {
    enum Ballot: Equatable, Sendable {
        case existing(Int)
        case waiting(Int)
        case selecting(Int)
        case noCandidates(Int)
        case incomplete(Int, count: Int)
        case opened(Int)
        case dayChanged
    }

    struct Result: Sendable {
        let ballot: Ballot
        let investigation: InvestigationReport?
        let refinement: RefinementStage?
        let refinementFailed: Bool
    }

    let ballots: any DailyBallots
    let editions: any TopicStore
    let select: @Sendable (Int) async throws -> TopicEdition
    let investigate: RunDueInvestigation
    var now: @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 }
    var refine: RefineReserve?

    // SQLite owns the checkpoints. A single wake handles at most today's edition
    // and one due case, including a newly opened ballot with an immediate result.
    func callAsFunction(policy: ConsultationPolicy) async throws -> Result {
        try Task.checkCancellation()
        let window = try policy.schedule.window(at: now())
        let day = window.day
        var checkedQueue = false
        var report: InvestigationReport?
        let ballot: Ballot
        do {
            let latest = try await ballots.latestPoll()
            if let latest, latest.day >= day {
                ballot = .existing(latest.day)
            } else if let latest, latest.closes >= window.end {
                // A previous ballot already covers the entire selection window.
                ballot = .waiting(latest.day)
            } else {
                var edition = try await editions.load(day: day)
                if edition.shortlist == nil {
                    // A late wake can find both a winner and an unprepared edition.
                    // Spend shared credits on the winner first. Frozen slates can
                    // open immediately, even if the connectors are unavailable.
                    if try await investigate.queue.hasDueCase() {
                        checkedQueue = true
                        report = try await investigate()
                    }
                    try Task.checkCancellation()
                    edition = try await select(day)
                }
                ballot = try await open(edition, day: day, previous: latest, policy: policy)
            }
        } catch EditorialError.busy {
            ballot = .selecting(day)
        } catch EditorialError.staleEdition {
            // A fenced writer may also have lost a race on the same day.
            ballot = try policy.schedule.window(at: now()).day == day ? .selecting(day) : .dayChanged
        } catch {
            // A ballot failure must not starve a winner that became due during selection.
            try Task.checkCancellation()
            if !checkedQueue { _ = try await investigate() }
            throw error
        }
        try Task.checkCancellation()
        if !checkedQueue { report = try await investigate() }
        // Use a separate idle wake. A late decision must not delay a poll or
        // turn a successful publication into a failed cycle.
        var refinement: RefinementStage?
        var failed = false
        if ballot == .existing(day), report == nil, let refine {
            do {
                refinement = try await refine(day: day)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
                failed = true
            }
        }
        return Result(ballot: ballot, investigation: report, refinement: refinement, refinementFailed: failed)
    }

    private func open(
        _ edition: TopicEdition, day: Int, previous: Consultation?, policy: ConsultationPolicy
    ) async throws -> Ballot {
        guard edition.day == day else { throw ConsultationError.invalidSlate }
        guard let ids = edition.shortlist else { return .selecting(day) }
        guard !ids.isEmpty else { return .noCandidates(day) }
        if policy.enabled && ids.count != TopicEdition.ballotSize {
            return .incomplete(day, count: ids.count)
        }
        if let previous, previous.closes > now() { return .waiting(previous.day) }

        // Opening rechecks overlap and date inside the write transaction.
        try Task.checkCancellation()
        let poll = try await ballots.openToday(day: day, policy: policy)
        return .opened(poll.day)
    }
}
