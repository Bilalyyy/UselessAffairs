/// Pass subject labels only. Complete questions invite the generator to copy them.
/// The independent reviewer still compares the actual questions.
struct ProposalBrief: Sendable {
    let day: Int
    var count = TopicEdition.batchSize
    var current: [String] = []
    var history: [String] = []
}

protocol EditorialDesk: Sendable {
    func propose(_ brief: ProposalBrief) async throws -> [Topic]
    func review(_ topics: [Topic], precedents: [[String]]) async throws -> [TopicReview]
}

protocol TopicStore: Sendable {
    func load(day: Int) async throws -> TopicEdition
    func foundingSeats(before day: Int) async throws -> Int
    func history(before day: Int) async throws -> [ArchivedTopic]
    func nationalReserve(before day: Int) async throws -> NationalReserve
    func reserve(_ edition: TopicEdition) async throws -> TopicEdition
    func save(_ edition: TopicEdition) async throws -> TopicEdition
}

struct SelectDailyTopics: Sendable {
    let store: any TopicStore
    let desk: any EditorialDesk

    var commission: FoundingCommission?
    var fallbackDesks: [any EditorialDesk] = []

    private func isRecoverable(_ error: any Error) -> Bool {
        (error as? EditorialError) == .invalidOutput || canSwitchModel(after: error)
    }

    private func request<Item>(
        edition: inout TopicEdition, active: inout Int,
        operation: (any EditorialDesk) async throws -> [Item]
    ) async throws -> [Item] {
        let stage = edition.next
        while true {
            try Task.checkCancellation()
            edition = try await store.reserve(edition)
            let current = active == 0 ? desk : fallbackDesks[active - 1]
            do {
                return try await operation(current)
            } catch {
                let recoverable = isRecoverable(error)
                let retry = recoverable && active < fallbackDesks.count && edition.next == stage
                if recoverable, !retry, !edition.reviews.isEmpty, stage == .propose || stage == .review {
                    // Keep the first assessed batch. The caller saves
                    // this choice with the debit so a later wake cannot restart the batch.
                    edition.skippedSupplement = true
                    return []
                }
                // Release the reservation while retaining the debit before retrying or stopping.
                edition = try await store.save(edition)
                guard retry else { throw error }
                active += 1
            }
        }
    }

    private func adjudicate(_ edition: inout TopicEdition, policy: EditorialPolicy) async throws {
        let ordinary = edition.ordinarySlate
        if ordinary.count == TopicEdition.ballotSize {
            edition.shortlist = ordinary
            return
        }
        let reserve = try await store.nationalReserve(before: edition.day)
        AppealsOffice(policy: policy).complete(&edition, from: reserve)
    }

    func callAsFunction(day: Int, oneStep: Bool = false) async throws -> TopicEdition {
        var edition = try await store.load(day: day)
        guard edition.shortlist == nil else { return edition }
        let history = try await store.history(before: day)
        let policy = EditorialPolicy(day: day, history: history)
        if commission != nil, edition.revision == 0 {
            edition.foundingSeats = try await store.foundingSeats(before: day)
        }
        // A pre-upgrade reservation may have reached Tavily. Close it as
        // inconclusive without repeating the search or refunding its debit.
        if let id = edition.pendingSearch {
            edition.decisions.append(.init(id: id, source: 0, reason: "Search interrupted."))
            edition.pendingSearch = nil
        }
        var active = 0
        repeat {
            try Task.checkCancellation()
            do {
                try await advance(&edition, policy: policy, active: &active)
            } catch InvestigationError.modelBudgetExceeded where !edition.reviews.isEmpty {
                // Another case can consume the last call between any two checkpoints.
                // Only the candidates already reviewed may stand without another call.
                try await adjudicate(&edition, policy: policy)
            }
            edition = try await store.save(edition)
        } while !oneStep && edition.shortlist == nil
        return edition
    }

    private func advance(_ edition: inout TopicEdition, policy: EditorialPolicy, active: inout Int) async throws {
        let day = edition.day
        let history = policy.history
        switch edition.next {
        case .propose:
            // Try the dossiers already on file before commissioning a second
            // batch. Never spend another call once a full ballot is possible.
            if !edition.topics.isEmpty {
                var trial = edition
                try await adjudicate(&trial, policy: policy)
                if trial.shortlist?.count == TopicEdition.ballotSize {
                    edition = trial
                    break
                }
            }
            let nominations = try commission?.nominations(
                seats: edition.topics.isEmpty ? edition.foundingSeats ?? 0 : 0, history: history
            ) ?? []
            if nominations.count == TopicEdition.batchSize {
                // Commit the motions with their first review reservation.
                // No generation call or debit is needed for a full batch.
                edition.topics = nominations
                try await review(&edition, policy: policy, active: &active)
                return
            }
            let brief = ProposalBrief(
                day: day, count: TopicEdition.batchSize - nominations.count,
                current: (edition.topics + nominations).map(\.subject),
                history: history.prefix(24).map { $0.topic.subject }
            )
            let topics = try await request(edition: &edition, active: &active) { current in
                let candidates = try await current.propose(brief)
                guard candidates.count == brief.count else { throw EditorialError.invalidOutput }
                // One malformed row must not discard seven independent proposals.
                let valid = candidates.filter { candidate in
                    candidate.ballotOnly == true && candidate.foundingReference == nil && (try? candidate.validate()) != nil
                        && !FoundingCommission.copiesAnotherMotion(candidate)
                }
                guard !valid.isEmpty || !nominations.isEmpty else { throw EditorialError.invalidOutput }
                return valid
            }
            // Sort mixed batches before review so list position does not reveal authorship.
            if !edition.topics.isEmpty { edition.supplementStarted = true }
            let batch = nominations + topics
            edition.topics += nominations.isEmpty ? batch : batch.sorted { $0.question < $1.question }
        case .review:
            try await review(&edition, policy: policy, active: &active)
        case .finalize:
            try await adjudicate(&edition, policy: policy)
        }
    }

    private func review(_ edition: inout TopicEdition, policy: EditorialPolicy, active: inout Int) async throws {
        let day = edition.day
        let history = policy.history
        let offset = edition.reviews.count
        let batch = Array(edition.topics.dropFirst(offset))
        let archive = EditorialPolicy(day: day, history: history + edition.topics.prefix(offset).map {
            ArchivedTopic(day: day, topic: $0)
        })
        let reviews = try await request(edition: &edition, active: &active) { current in
            let results = try await current.review(batch, precedents: batch.map(archive.closest))
            guard results.map(\.id).sorted() == Array(batch.indices) else { throw EditorialError.invalidOutput }
            // Preserve one journal entry per candidate so a resumed review keeps its IDs.
            // An unusable assessment cannot admit a topic or discard its valid peers.
            guard results.allSatisfy({ $0.verdict != nil }), results.contains(where: { (try? $0.validate()) != nil }) else {
                throw EditorialError.invalidOutput
            }
            return results.map { review in
                guard (try? review.validate()) != nil else {
                    return TopicReview.ranked(review.id, .unsuitable, reason: "Invalid assessment.")
                }
                return review
            }
        }
        for review in reviews {
            let id = offset + review.id
            let duplicate = archive.history.contains { batch[review.id].isNearDuplicate(of: $0.topic) }
            guard let verdict = review.verdict else { throw EditorialError.invalidOutput }
            edition.reviews.append(.ranked(id, duplicate ? .duplicate : verdict, reason: review.reason))
        }
    }
}
