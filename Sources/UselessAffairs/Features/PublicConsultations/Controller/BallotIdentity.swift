import Crypto
import Foundation

struct BallotIdentity {
    let name: String
    let cookie: String
    let token: String
    let marker: String

    static func cookieName(day: Int, secure: Bool) -> String {
        (secure ? "__Host-" : "") + "mua-ballot-\(day)"
    }

    init(snapshot: ConsultationSnapshot, secure: Bool, value: String?) {
        let key = SymmetricKey(data: snapshot.key)
        func sign(_ text: String) -> String {
            Data(HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: key)).base64EncodedString()
        }
        name = Self.cookieName(day: snapshot.poll.day, secure: secure)
        let parts = value?.split(separator: ".", omittingEmptySubsequences: false) ?? []
        let id: String
        if parts.count == 2, let uuid = UUID(uuidString: String(parts[0])),
           let signature = Data(base64Encoded: String(parts[1])),
           HMAC<SHA256>.isValidAuthenticationCode(signature, authenticating: Data(uuid.uuidString.utf8), using: key) {
            id = uuid.uuidString
        } else {
            id = UUID().uuidString
        }
        cookie = id + "." + sign(id)
        marker = sign("participation:" + id)
        token = sign("form:" + id)
    }
}

// Bound aggregate work and repeated requests without retaining a citizen's IP.
actor BallotThrottle {
    private var start = ContinuousClock.now
    // A process-local hash is sufficient for throttling. Do not retain the
    // database marker in memory while waiting for the next request.
    private var attempts: [Int: Int] = [:]
    private var total = 0

    func allow(_ marker: String) -> Bool {
        if start.duration(to: .now) >= .seconds(60) {
            start = .now
            attempts.removeAll()
            total = 0
        }
        let bucket = marker.hashValue
        guard total < 300, attempts[bucket, default: 0] < 5 else { return false }
        total += 1
        attempts[bucket, default: 0] += 1
        return true
    }
}
