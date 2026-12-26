struct CountHyphens {
    func callAsFunction(_ names: [String]) throws -> HyphenRanking {
        guard !names.isEmpty else { throw InvestigationError.noObservations }

        var maximum = 0
        var leaders: [String] = []
        for name in names {
            try Task.checkCancellation()
            // Count only ASCII hyphen-minus (U+002D). Other dashes are distinct.
            let count = name.utf8.count { $0 == UInt8(ascii: "-") }
            if count > maximum {
                maximum = count
                leaders.removeAll(keepingCapacity: true)
            }
            if count == maximum {
                leaders.append(name)
            }
        }
        return HyphenRanking(leaders: leaders, maximum: maximum)
    }
}
