protocol EditorialDesk: Sendable {
    func propose(day: Int, avoid: [String]) async throws -> [Topic]
    func review(_ topics: [Topic], precedents: [[String]]) async throws -> [TopicReview]
    func verify(_ edition: TopicEdition, ids: [Int]) async throws -> [EvidenceReview]
}

protocol TopicStore: Sendable {
    func load(day: Int) async throws -> TopicEdition
    func history(before day: Int) async throws -> [ArchivedTopic]
    func nationalReserve(before day: Int) async throws -> NationalReserve
    func reserve(_ edition: TopicEdition, search: Int?, quota: SearchQuota?) async throws -> TopicEdition
    func save(_ edition: TopicEdition) async throws -> TopicEdition
}

struct SelectDailyTopics: Sendable {
    let store: any TopicStore
    let desk: any EditorialDesk
    let search: any WebSearch

    var fallbackDesks: [any EditorialDesk] = []

    private func isRecoverable(_ error: any Error) -> Bool {
        (error as? EditorialError) == .invalidOutput || canSwitchModel(after: error)
    }

    private func request<Item>(
        edition: inout TopicEdition, active: inout Int,
        operation: (any EditorialDesk, TopicEdition) async throws -> [Item]
    ) async throws -> [Item] {
        let stage = edition.next
        while true {
            try Task.checkCancellation()
            edition = try await store.reserve(edition, search: nil, quota: nil)
            let current = active == 0 ? desk : fallbackDesks[active - 1]
            do {
                return try await operation(current, edition)
            } catch {
                let recoverable = isRecoverable(error)
                let retry = recoverable && active < fallbackDesks.count && edition.next == stage
                if recoverable, !retry, !edition.scores.isEmpty, stage == .propose || stage == .review {
                    // Keep the first batch and its verification budget. The caller saves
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
        let verified = edition.verifiedSlate
        if verified.count == TopicEdition.ballotSize {
            edition.shortlist = verified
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
        case .interrupted(let id):
            // A crashed request may have consumed its credit. Never issue it again.
            edition.decisions.append(.init(id: id, source: 0, reason: "Search interrupted."))
            edition.pendingSearch = nil
        case .propose:
            // Try the dossiers already on file before commissioning a second
            // batch. Keep screening fresh candidates until the normal cutoff.
            if !edition.topics.isEmpty {
                var trial = edition
                try await adjudicate(&trial, policy: policy)
                if trial.shortlist?.count == TopicEdition.ballotSize {
                    edition.skippedSupplement = true
                    break
                }
            }
            let avoid = edition.topics.map(\.question) + history.prefix(24).map { $0.topic.question }
            let topics = try await request(edition: &edition, active: &active) { current, _ in
                let candidates = try await current.propose(day: day, avoid: avoid)
                guard candidates.count == TopicEdition.batchSize else { throw EditorialError.invalidOutput }
                // One malformed row must not discard seven independent proposals.
                let valid = candidates.filter { (try? $0.validate()) != nil }
                guard !valid.isEmpty else { throw EditorialError.invalidOutput }
                return valid
            }
            edition.topics += topics
        case .review:
            let offset = edition.reviews.count
            let batch = Array(edition.topics.dropFirst(offset))
            let archive = EditorialPolicy(day: day, history: history + edition.topics.prefix(offset).map {
                ArchivedTopic(day: day, topic: $0)
            })
            let reviews = try await request(edition: &edition, active: &active) { current, _ in
                let results = try await current.review(batch, precedents: batch.map(archive.closest))
                guard results.map(\.id).sorted() == Array(batch.indices) else { throw EditorialError.invalidOutput }
                // Preserve one journal entry per candidate so a resumed review keeps its IDs.
                // An unusable assessment cannot admit a topic or discard its valid peers.
                guard results.contains(where: { (try? $0.validate()) != nil }) else {
                    throw EditorialError.invalidOutput
                }
                return results.map { review in
                    guard (try? review.validate()) != nil else {
                        return TopicReview.excluded(id: review.id)
                    }
                    return review
                }
            }
            for review in reviews {
                let id = offset + review.id
                if let score = policy.score(batch[review.id], review: review) { edition.scores[id] = score }
                edition.reviews.append(.init(id: id, safe: review.safe, duplicate: review.duplicate,
                                             scores: review.scores, reason: review.reason))
            }
        case .search(let id):
            let quota = try await search.quota(timeout: .seconds(10))
            do {
                edition = try await store.reserve(edition, search: id, quota: quota)
            } catch InvestigationError.searchBudgetExceeded {
                // Preserve usable evidence for review, including across --one-step invocations.
                edition.quotaExhausted = true
                break
            }
            let result = try await search.search(edition.topics[id].query, timeout: .seconds(15))
            guard InvestigationProgress.pending.acceptsWebEvidence(.received(result)) else {
                throw EditorialError.invalidOutput
            }
            edition.checks[id] = result
            edition.pendingSearch = nil
        case .verify(let ids):
            let findings = try await request(edition: &edition, active: &active) { current, snapshot in
                let results = try await current.verify(snapshot, ids: ids)
                guard results.map(\.id).sorted() == ids.sorted() else { throw EditorialError.invalidOutput }
                for finding in results {
                    guard let evidence = snapshot.checks[finding.id],
                          (0...evidence.sources.count).contains(finding.source),
                          QuestionAssessment.isPlainText(finding.reason, maximumBytes: 240) else {
                        throw EditorialError.invalidOutput
                    }
                }
                return results
            }
            edition.decisions += findings
        case .finalize:
            try await adjudicate(&edition, policy: policy)
        }
    }
}
