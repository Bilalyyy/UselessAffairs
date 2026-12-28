import AsyncHTTPClient
import Foundation

struct PublicRecordCheck: Sendable {
    let send: SpriteTransport.Send

    // The shared client disallows redirects. A login page or a private Sprite
    // must never qualify as the public record linked from an announcement.
    func verify(_ origin: PublicOrigin, _ event: PressEvent) async throws {
        let url = origin.value + event.path
        let (status, body) = try await send(HTTPClientRequest(url: url), .seconds(5))
        guard status == 200, String(decoding: body, as: UTF8.self).contains(
            #"<link rel="canonical" href="\#(url)">"#
        ) else { throw CommunicationError.inaccessibleRecord }
    }
}
