/// Read historical marks when replaying a legacy admission or inaugural appeal.
struct InstitutionalAssessment {
    static let relevance = [("publicBenefit", 20), ("jurisdiction", 20),
                            ("necessity", 10), ("proportionality", 10)]
    static let quality = [("feasibility", 15), ("accessibility", 10), ("originality", 15)]
    static let criteria = relevance + quality
    static let relevanceCeiling = relevance.reduce(0) { $0 + $1.1 }

    let points: [Int]

    init?(ratings: [Int]) {
        guard ratings.count == Self.criteria.count, ratings.allSatisfy({ (0...10).contains($0) }) else { return nil }
        points = zip(ratings, Self.criteria).map { TopicReview.weightedPoints($0, maximum: $1.1) }
    }

    // The seven weighted marks are stored in their original direction. Six
    // marks unambiguously identify the preceding, all-positive journal format.
    init?(points: [Int]) {
        guard points.count == Self.criteria.count,
              zip(points, Self.criteria).allSatisfy({ (0...$1.1).contains($0) }) else { return nil }
        self.points = points
    }

    var relevance: Int { points.prefix(Self.relevance.count).reduce(0, +) }
    var quality: ArraySlice<Int> { points.dropFirst(Self.relevance.count) }
    var merit: Int { Self.relevanceCeiling - relevance + quality.reduce(0, +) }
    var feasibility: Int { points[4] }
    var accessibility: Int { points[5] }
    var originality: Int { points[6] }

    func qualifies(onAppeal: Bool) -> Bool {
        // Originality contributes to merit and breaks ties. A low subjective
        // mark alone cannot veto a familiar premise. Duplicate checks stay binding.
        relevance <= Self.relevanceCeiling / 2 && feasibility >= 8 && accessibility >= 5
            && merit >= (onAppeal ? 50 : 60)
    }
}
