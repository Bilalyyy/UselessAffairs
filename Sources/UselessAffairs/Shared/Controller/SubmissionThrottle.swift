// Bound aggregate work and repeated requests without retaining a citizen's IP.
actor SubmissionThrottle {
    private var start = ContinuousClock.now
    // A process-local hash is sufficient for throttling. Do not retain the
    // database marker in memory while waiting for the next request.
    private var attempts: [Int: Int] = [:]
    private var total = 0

    /// Anonymous reads use only the process-wide limit.
    func allow(_ marker: String?) -> Bool {
        if start.duration(to: .now) >= .seconds(60) {
            start = .now
            attempts.removeAll()
            total = 0
        }
        guard total < 300 else { return false }
        if let marker {
            let bucket = marker.hashValue
            guard attempts[bucket, default: 0] < 5 else { return false }
            attempts[bucket, default: 0] += 1
        }
        total += 1
        return true
    }
}
