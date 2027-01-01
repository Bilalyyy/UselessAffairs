protocol EditorialDesk: Sendable {
    // Keep the generator blind to nominations, earlier batches and the archive.
    func propose(count: Int) async throws -> [Topic]
    func review(_ topics: [Topic], precedents: [[EditorialPrecedent]]) async throws -> [TopicReview]
}

protocol TopicStore: InstitutionalMemory {
    func load(day: Int) async throws -> TopicEdition
    func foundingSeats(before day: Int) async throws -> Int
    func unseenStock(before day: Int) async throws -> UnseenStock
    func nationalReserve(before day: Int) async throws -> NationalReserve
    func reserve(_ edition: TopicEdition) async throws -> TopicEdition
    func save(_ edition: TopicEdition) async throws -> TopicEdition
}

struct SelectDailyTopics: Sendable {
    let store: any TopicStore
    let commission: FoundingCommission?
    typealias MakeDesks = @Sendable () throws -> (any EditorialDesk, [any EditorialDesk])
    private let makeDesks: MakeDesks

    init(store: any TopicStore, commission: FoundingCommission? = nil,
         makeDesks: @escaping MakeDesks) {
        self.store = store
        self.commission = commission
        self.makeDesks = makeDesks
    }

    init(store: any TopicStore, desk: any EditorialDesk, commission: FoundingCommission? = nil,
         fallbackDesks: [any EditorialDesk] = []) {
        self.init(store: store, commission: commission) { (desk, fallbackDesks) }
    }

    func callAsFunction(day: Int, oneStep: Bool = false, availableCalls: Int = .max) async throws -> TopicEdition {
        var edition = try await store.load(day: day)
        guard edition.shortlist == nil else { return edition }
        if edition.revision == 0 {
            edition.reviewedThrough = try await store.latestPrecedent(before: day)
        }
        if commission != nil, edition.revision == 0 {
            edition.foundingSeats = try await store.foundingSeats(before: day)
        }
        // Finish the authored handover before drawing on autonomous dossiers.
        // Freeze a partial draw with the first paid reservation for safe retries.
        if edition.revision == 0, edition.foundingSeats ?? 0 == 0 {
            let stock = try await store.unseenStock(before: day)
            stock.seed(&edition)
            if edition.isStockBallot {
                try Task.checkCancellation()
                return try await store.save(edition)
            }
        }
        // A pre-upgrade reservation may have reached Tavily. Close it as
        // inconclusive without repeating the search or refunding its debit.
        if let id = edition.pendingSearch {
            edition.decisions.append(.init(id: id, source: 0, reason: "Search interrupted."))
            edition.pendingSearch = nil
        }
        var session = EditorialSession(store: store, commission: commission,
                                       availableCalls: availableCalls, makeDesks: makeDesks)
        repeat {
            try Task.checkCancellation()
            do {
                try await session.advance(&edition)
            } catch InvestigationError.modelBudgetExceeded where edition.hasFreshReviews {
                // Another case can consume the last call between any two checkpoints.
                // Only the candidates already reviewed may stand without another call.
                try await session.adjudicate(&edition)
            }
            edition = try await store.save(edition)
        } while !oneStep && edition.shortlist == nil
        return edition
    }
}

// The model choice lasts for one wake. Local decisions and resumed
// adjudications can finish without any connector discovery.
private struct EditorialSession {
    let store: any TopicStore
    let commission: FoundingCommission?
    let availableCalls: Int
    let makeDesks: SelectDailyTopics.MakeDesks
    var desks: [any EditorialDesk] = []
    var active = 0

    private func isRecoverable(_ error: any Error) -> Bool {
        (error as? EditorialError) == .invalidOutput || canSwitchModel(after: error)
    }

    private mutating func request<Item>(
        edition: inout TopicEdition,
        operation: (any EditorialDesk) async throws -> [Item]
    ) async throws -> [Item] {
        let stage = edition.next
        if desks.isEmpty {
            // The store checks the live balance again at each reservation.
            guard availableCalls >= edition.callsNeeded else { throw InvestigationError.modelBudgetExceeded }
            let (primary, fallbacks) = try makeDesks()
            desks = [primary] + fallbacks
        }
        while true {
            try Task.checkCancellation()
            edition = try await store.reserve(edition)
            do {
                return try await operation(desks[active])
            } catch {
                let recoverable = isRecoverable(error)
                let retry = recoverable && active + 1 < desks.count && edition.next == stage
                if recoverable, !retry, edition.hasFreshReviews, stage == .propose || stage == .review {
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

    func adjudicate(_ edition: inout TopicEdition) async throws {
        let ordinary = edition.ordinarySlate
        if ordinary.count == TopicEdition.ballotSize {
            edition.shortlist = ordinary
            return
        }
        let reserve = try await store.nationalReserve(before: edition.day)
        let inaugural = reserve.inauguralEdition
        let candidates = edition.topics + reserve.available(on: edition.day).map(\.topic) + (inaugural?.topics ?? [])
        var history = try await store.conflicts(for: candidates, before: edition.day)
        // Rotation penalties apply only to the legacy scored appeals.
        if edition.reviews.contains(where: { $0.verdict == nil }) || inaugural != nil {
            history += try await store.recentHistory(before: edition.day)
        }
        AppealsOffice(policy: EditorialPolicy(day: edition.day, history: history)).complete(&edition, from: reserve)
    }

    mutating func advance(_ edition: inout TopicEdition) async throws {
        switch edition.next {
        case .propose:
            // Try the dossiers already on file before commissioning a second
            // batch. Never spend another call once a full ballot is possible.
            if edition.hasFreshProposals {
                var trial = edition
                try await adjudicate(&trial)
                if trial.shortlist?.count == TopicEdition.ballotSize {
                    edition = trial
                    break
                }
            }
            let seats = edition.topics.isEmpty ? edition.foundingSeats ?? 0 : 0
            let nominations: [Topic]
            if let commission, seats > 0 {
                let conflicts = try await store.conflicts(for: FoundingCommission.catalogue, before: edition.day)
                nominations = try commission.nominations(seats: seats, history: conflicts)
            } else {
                nominations = []
            }
            if nominations.count == TopicEdition.batchSize {
                // Commit the motions with their first review reservation.
                // No generation call or debit is needed for a full batch.
                edition.topics = nominations
                try await review(&edition)
                return
            }
            let count = TopicEdition.batchSize - nominations.count
            let supplement = edition.hasFreshProposals
            // One supplemental question can fill the last vacancy.
            let minimum = supplement ? 1 : max(0, TopicEdition.ballotSize - nominations.count - edition.stockCount)
            let topics = try await request(edition: &edition) { current in
                let candidates = try await current.propose(count: count)
                guard candidates.count <= count else { throw EditorialError.invalidOutput }
                // One malformed row must not discard seven independent proposals.
                let valid = candidates.filter { candidate in
                    candidate.ballotOnly == true && candidate.foundingReference == nil && (try? candidate.validate()) != nil
                        && !FoundingCommission.copiesAnotherMotion(candidate)
                }
                guard valid.count >= minimum else { throw EditorialError.invalidOutput }
                return valid
            }
            // Sort mixed batches before review so list position does not reveal authorship.
            if supplement { edition.supplementStarted = true }
            let batch = nominations + topics
            edition.topics += nominations.isEmpty ? batch : batch.sorted { $0.question < $1.question }
        case .review:
            try await review(&edition)
        case .finalize:
            try await adjudicate(&edition)
        }
    }

    private mutating func review(_ edition: inout TopicEdition) async throws {
        let offset = edition.reviews.count
        let batch = Array(edition.topics.dropFirst(offset))
        var matches = try await store.matches(for: batch, before: edition.day, excluding: nil)
        guard matches.count == batch.count else { throw EditorialError.invalidOutput }
        for index in batch.indices {
            for topic in edition.topics.prefix(offset) {
                matches[index].consider(ArchivedTopic(day: edition.day, topic: topic), for: batch[index])
            }
        }
        let precedents = matches.map(\.references)
        let reviews = try await request(edition: &edition) { current in
            let results = try await current.review(batch, precedents: precedents)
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
            let resolved = try matches[review.id].resolve(review, id: offset + review.id)
            edition.reviews.append(resolved)
        }
    }
}
