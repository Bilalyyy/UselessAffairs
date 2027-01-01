import AsyncHTTPClient
import Crypto
import Foundation
import NIOHTTP1

struct TigrisArchive: VoiceArchive {
    private let bucket: String
    private let gateway: SpriteGateway
    private let transport: SpriteTransport

    init(bucket: String, discovery: String, transport: SpriteTransport) throws {
        guard Self.validBucket(bucket) else { throw ConnectorError.unsupportedGateway }
        self.bucket = bucket
        gateway = try SpriteGateway(discovery: discovery, provider: .tigris)
        self.transport = transport
    }

    // Restrict the public origin to one DNS label on the Tigris delivery domain.
    // The gateway, upstream configuration and private object keys never go to Leaf.
    private static func validBucket(_ name: String) -> Bool {
        name.wholeMatch(of: /[a-z0-9][a-z0-9-]{1,61}[a-z0-9]/) != nil
    }

    static func origin(bucket: String) -> String? {
        validBucket(bucket) ? "https://\(bucket).t3.tigrisfiles.io" : nil
    }

    static func origin(of url: String, day: Int) -> String? {
        guard let host = URLComponents(string: url)?.host,
              let bucket = host.split(separator: ".").first, let origin = origin(bucket: String(bucket)) else { return nil }
        let prefix = "\(origin)/parliament/\(day)/"
        guard url.hasPrefix(prefix), url.dropFirst(prefix.count).wholeMatch(of: /[a-f0-9]{64}\.mp3/) != nil
        else { return nil }
        return origin
    }

    func publish(_ audio: Data, day: Int) async throws -> String {
        guard Sitting.isSession(day), !audio.isEmpty, audio.count <= 4_000_000 else {
            throw RecordingError.invalidReceipt
        }
        // A repeated PUT of the same performance has the same immutable key.
        let digest = SHA256.hash(data: audio).map { String(format: "%02x", $0) }.joined()
        let key = "parliament/\(day)/\(digest).mp3"
        var request = HTTPClientRequest(url: "\(gateway.endpoint)/\(bucket)/\(key)")
        request.method = .PUT
        request.headers.add(name: "Content-Type", value: "audio/mpeg")
        request.headers.add(name: "Cache-Control", value: "public, max-age=31536000, immutable")
        request.body = .bytes(Array(audio))
        _ = try await transport.execute(request, timeout: .seconds(15))
        return "https://\(bucket).t3.tigrisfiles.io/\(key)"
    }
}
