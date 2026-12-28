protocol RefinementDesk: Sendable {
    func rewrite(_ brief: ReserveRefinement) async throws -> Topic
    /// Return marks in presentation order, or no marks for a different matter.
    func compare(_ first: Topic, _ second: Topic, precedents: [String]) async throws -> [TopicReview]
}

enum RefinementStage: String, Codable, Sendable {
    case drafting, drafted, comparing, adopted, retained

    func allows(_ next: Self) -> Bool {
        switch (self, next) {
        case (.drafting, .drafted), (.drafting, .retained), (.drafted, .comparing),
             (.comparing, .adopted), (.comparing, .retained): true
        default: false
        }
    }
}

extension ResearchBudget {
    func canRefine(during poll: Consultation, at time: Double, calls: Int) -> Bool {
        let midnight = Double(poll.day + 1) * 86_400
        // Each call can take 120 seconds. Finish before a deadline or quota rollover.
        guard poll.isOpen(at: time), min(midnight, poll.closes) - time > Double(calls * 120 + 60)
        else { return false }
        let protected = poll.closes < midnight ? Self.maximumResearchCalls : 0
        return modelCallsToday + calls + protected <= Self.dailyModelCalls
    }
}

enum RefinementAvailability: Sendable {
    case start, resume(ReserveRefinement), unavailable
}

protocol RefinementStore: Sendable {
    func availability(on day: Int) async throws -> RefinementAvailability
    /// A provider step and its Treasury debit commit together, before the call.
    func advance(_ job: ReserveRefinement, on day: Int, to stage: RefinementStage) async throws -> Bool
}

struct RefineReserve: Sendable {
    let editions: any TopicStore
    let store: any RefinementStore
    let makeDesk: @Sendable () throws -> any RefinementDesk

    func callAsFunction(day: Int) async throws -> RefinementStage? {
        try Task.checkCancellation()
        let needsDraft: Bool
        var job: ReserveRefinement
        switch try await store.availability(on: day) {
        case .unavailable: return nil
        case .resume(let pending):
            job = pending
            needsDraft = false
        case .start:
            // Include today's open ballot to exclude matters already recalled.
            // The reflection period restricts standing again, not editorial work.
            let reserve = try await editions.nationalReserve(before: day + 1)
            guard let candidate = reserve.entries.lazy.compactMap(ReserveRefinement.init).first else { return nil }
            job = candidate
            needsDraft = true
        }

        let history = try await editions.history(before: day + 1).filter {
            $0.day != job.origin || $0.topic != job.original
        }
        let desk = try makeDesk()
        if needsDraft {
            guard try await store.advance(job, on: day, to: .drafting) else { return nil }
            let draft = try await desk.rewrite(job)
            guard job.permits(draft, history: history) else {
                return try await store.advance(job, on: day, to: .retained) ? .retained : nil
            }
            job.draft = draft
            guard try await store.advance(job, on: day, to: .drafted) else { return nil }
        }

        try Task.checkCancellation()
        guard let draft = job.draft, job.permits(draft, history: history),
              try await store.advance(job, on: day, to: .comparing) else { return nil }
        let precedents = EditorialPolicy(day: day, history: history).closest(to: draft)
        // The reviewer sees neither the brief nor which version is the original.
        // Restore original-first order only after the two ratings have been sealed.
        let draftFirst = day.isMultiple(of: 2)
        let (first, second) = draftFirst ? (draft, job.original) : (job.original, draft)
        var results = try await desk.compare(first, second, precedents: precedents)
        if draftFirst { results.reverse() }
        let outcome: RefinementStage = job.accepts(results) ? .adopted : .retained
        job.comparison = results
        return try await store.advance(job, on: day, to: outcome) ? outcome : nil
    }
}
