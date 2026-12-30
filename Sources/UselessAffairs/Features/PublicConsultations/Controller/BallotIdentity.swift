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
