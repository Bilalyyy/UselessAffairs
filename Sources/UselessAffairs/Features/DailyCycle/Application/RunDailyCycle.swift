import Foundation

protocol DailyBallots: LatestBallotReader {
    func openToday(day: Int, policy: ConsultationPolicy) async throws -> Consultation
}

struct RunDailyCycle: Sendable {
    enum Ballot: Equatable, Sendable {
        case reserved(Int)
        case deferred(Int)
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
        let appointment: Appointment?
        let hearing: HearCitizenMotion.Outcome?
        let review: ReviewDecrees.Outcome?
    }

    let ballots: any DailyBallots
    let select: SelectDailyTopics
    var editions: any TopicStore { select.store }
    let investigate: RunDueInvestigation
    var now: @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 }
    var refine: RefineReserve?
    var agenda: (any SessionAgenda)?
    var hearMotion: HearCitizenMotion?
    var reviewDecrees: ReviewDecrees?

    // SQLite owns the checkpoints. A single wake handles at most today's edition
    // and one due case, including a newly opened ballot with an immediate result.
    func callAsFunction(policy: ConsultationPolicy) async throws -> Result {
        try Task.checkCancellation()
        if policy.schedule == .sessions {
            return try await runSession(policy)
        }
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
                    edition = try await select(day: day)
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
        return try await result(for: ballot, day: day, report: report)
    }

    private func result(
        for ballot: Ballot, day: Int, report: InvestigationReport?, appointment: Appointment? = nil,
        hearing: HearCitizenMotion.Outcome? = nil, review: ReviewDecrees.Outcome? = nil
    ) async throws -> Result {
        // Use a separate idle wake. A late decision must not delay a poll or
        // turn a successful publication into a failed cycle.
        var refinement: RefinementStage?
        var failed = false
        if ballot == .existing(day), report == nil, appointment == nil, hearing == nil, review == nil, let refine {
            do {
                refinement = try await refine(day: day)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
                failed = true
            }
        }
        return Result(ballot: ballot, investigation: report, refinement: refinement, refinementFailed: failed,
                      appointment: appointment, hearing: hearing, review: review)
    }

    // Always give a real winner priority. If the work crosses a boundary,
    // recalculate the next opening instead of replaying missed elections.
    private func runSession(_ policy: ConsultationPolicy) async throws -> Result {
        guard let agenda else { throw ConsultationError.configuration }
        try await agenda.releaseOrders()
        let report: InvestigationReport?
        do {
            report = try await investigate(pacedAt: now())
        } catch InvestigationError.modelBudgetExceeded {
            // A shared quota pause is expected. A case-specific failure still
            // needs the normal diagnostic and retry path.
            guard try await agenda.availableCalls() == 0 else { throw InvestigationError.modelBudgetExceeded }
            report = nil
        }
        try Task.checkCancellation()
        let appointment = try await agenda.callNext()
        // A delayed winner takes priority. The durable docket can resume
        // even if the citizen sitting has ended or no new filing was called.
        var hearing: HearCitizenMotion.Outcome?
        if report == nil, let hearMotion {
            do {
                hearing = try await hearMotion(pacedBy: now)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
                hearing = .deferred
            }
        }
        // A called review survives missed wakes, but never pre-empts a
        // winning case or an active citizen hearing.
        var review: ReviewDecrees.Outcome?
        if report == nil, hearing == nil, let reviewDecrees {
            do {
                review = try await reviewDecrees(pacedBy: now)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
                review = .deferred
            }
        }
        let upcoming = Sitting(at: now()).next
        let ballot: Ballot
        do {
            ballot = try await prepare(upcoming, policy: policy, agenda: agenda)
        } catch EditorialError.busy {
            ballot = .selecting(upcoming.id)
        } catch EditorialError.staleEdition {
            ballot = .dayChanged
        } catch InvestigationError.modelBudgetExceeded {
            ballot = .deferred(upcoming.id)
        }
        return try await result(for: ballot, day: upcoming.id, report: report,
                                appointment: appointment, hearing: hearing, review: review)
    }

    private func prepare(_ slot: Sitting, policy: ConsultationPolicy, agenda: any SessionAgenda) async throws -> Ballot {
        let latest = try await ballots.latestPoll()
        if let latest {
            if latest.day >= slot.id { return .existing(latest.day) }
            if latest.closes > now() { return .waiting(latest.day) }
        }
        if try await agenda.reserved(for: slot) { return .reserved(slot.id) }
        if slot.procedure == .exOfficio, let reviewDecrees, try await reviewDecrees.docket.schedule(for: slot) {
            return .reserved(slot.id)
        }
        guard slot.start - now() >= Sitting.minimumVotingTime else { return .deferred(slot.id) }
        var edition = try await editions.load(day: slot.id)
        if edition.shortlist == nil {
            // A stock ballot needs no allowance. The first paid reservation
            // checks the remaining allowance inside its write transaction.
            edition = try await select(day: slot.id, availableCalls: agenda.availableCalls())
        }
        try Task.checkCancellation()
        return try await open(edition, day: slot.id, previous: latest, policy: policy)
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
