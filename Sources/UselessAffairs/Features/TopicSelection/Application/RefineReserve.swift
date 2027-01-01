protocol RefinementDesk: Sendable {
    func rewrite(_ brief: ReserveRefinement) async throws -> Topic
    func compare(_ first: Topic, _ second: Topic, precedents: [String]) async throws -> BlindReview
}

enum RefinementStage: String, Codable, Sendable {
    case drafting, drafted, comparing, adopted, retained

    func allows(_ next: Self) -> Bool {
        switch (self, next) {
        case (.drafting, .drafted), (.drafting, .retained), (.drafted, .comparing),
             (.drafted, .retained), (.comparing, .adopted), (.comparing, .retained): true
        default: false
        }
    }
}

extension ResearchBudget {
    func canRefine(during poll: Consultation, at time: Double, calls: Int) -> Bool {
        let midnight = Double(Sitting.day(of: poll.day) + 1) * 86_400
        // A saved draft can wait for another sitting, but cannot cross UTC midnight.
        // Leave a minute before publication and recheck before the blind comparison.
        let beforeClose = Sitting.isSession(poll.day) ? 1 : calls
        guard poll.isOpen(at: time),
              poll.closes - time > Double(beforeClose * EditorialPolicy.callTimeoutSeconds + 60),
              midnight - time > Double(calls * EditorialPolicy.callTimeoutSeconds + 60)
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
            let stock = try await editions.unseenStock(before: day + 1)
            if let alternate = stock.refinement {
                job = alternate
            } else {
                let reserve = try await editions.nationalReserve(before: day + 1)
                guard let candidate = reserve.entries.lazy.compactMap(ReserveRefinement.init).first else { return nil }
                job = candidate
            }
            needsDraft = true
        }

        let desk = try makeDesk()
        let proposed: Topic?
        if needsDraft {
            guard try await store.advance(job, on: day, to: .drafting) else { return nil }
            proposed = try await desk.rewrite(job)
        } else {
            proposed = job.draft
        }

        guard let draft = proposed, job.acceptsDraft(draft) else {
            return try await store.advance(job, on: day, to: .retained) ? .retained : nil
        }
        // Save the paid response before the fallible lookup. A resumed draft
        // must clear the current archive before a comparison can be charged.
        if needsDraft {
            job.draft = draft
            guard try await store.advance(job, on: day, to: .drafted) else { return nil }
        }
        try Task.checkCancellation()
        let original = ArchivedTopic(day: job.origin, topic: job.original)
        let matches = try await editions.matches(for: [draft], before: day + 1, excluding: original)
        guard let assessment = matches.first else { throw EditorialError.invalidOutput }
        guard assessment.nearCopy == nil else {
            return try await store.advance(job, on: day, to: .retained) ? .retained : nil
        }
        guard try await store.advance(job, on: day, to: .comparing) else {
            return needsDraft ? .drafted : nil
        }
        let precedents = assessment.references.map(\.question)
        // The reviewer sees neither the brief nor which version is the original.
        let draftFirst = Sitting.day(of: day).isMultiple(of: 2)
        let (first, second) = draftFirst ? (draft, job.original) : (job.original, draft)
        let review = try await desk.compare(first, second, precedents: precedents)
        job.record(review, draftFirst: draftFirst)
        let outcome: RefinementStage = job.approved ? .adopted : .retained
        return try await store.advance(job, on: day, to: outcome) ? outcome : nil
    }
}
