struct CountHyphens {
    // Only U+2010 HYPHEN and U+2011 NON-BREAKING HYPHEN are alternatives.
    // En dashes, em dashes and minus signs remain distinct under both rules.
    private func isVariant(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value == 0x2010 || scalar.value == 0x2011
    }

    func variantNameCount(in names: [String]) throws -> Int {
        try names.count { name in
            try Task.checkCancellation()
            return name.unicodeScalars.contains(where: isVariant)
        }
    }

    func callAsFunction(_ names: [String], includingVariants: Bool = false) throws -> Ranking {
        guard !names.isEmpty else { throw InvestigationError.noObservations }

        var maximum = 0
        var leaders: [String] = []
        for name in names {
            try Task.checkCancellation()
            let count = name.unicodeScalars.count { $0 == "-" || (includingVariants && isVariant($0)) }
            if count > maximum {
                maximum = count
                leaders.removeAll(keepingCapacity: true)
            }
            if count == maximum {
                leaders.append(name)
            }
        }
        return Ranking(leaders: leaders, maximum: maximum)
    }
}
