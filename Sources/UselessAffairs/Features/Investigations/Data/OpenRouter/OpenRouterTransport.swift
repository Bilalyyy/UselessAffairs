import AsyncHTTPClient
import Foundation
import NIOCore
import NIOHTTP1

struct OpenRouterTransport: Sendable {
    typealias Send = @Sendable (HTTPClientRequest, Duration) async throws -> (Int, Data)
    let send: Send

    init(send: @escaping Send) {
        self.send = send
    }

    init(client: HTTPClient) {
        self.init { request, timeout in
            let parts = timeout.components
            let milliseconds = parts.seconds * 1000 + parts.attoseconds / 1_000_000_000_000_000
            guard milliseconds > 0 else { throw InvestigationError.plannerTimedOut }
            let response = try await client.execute(request, timeout: .milliseconds(milliseconds))
            let status = Int(response.status.code)
            guard status == 200 else { return (status, Data()) }
            let buffer = try await response.body.collect(upTo: 64 * 1024)
            return (status, Data(buffer.readableBytesView))
        }
    }

    func post(_ body: Data, to connector: SpriteOpenRouterConnector, timeout: Duration) async throws -> Data {
        var request = HTTPClientRequest(url: connector.endpoint)
        request.method = .POST
        request.headers.add(name: "Content-Type", value: "application/json")
        request.body = .bytes(Array(body))
        let result: (Int, Data)
        do {
            try Task.checkCancellation()
            result = try await send(request, timeout)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as InvestigationError {
            throw error
        } catch {
            try Task.checkCancellation()
            throw OpenRouterError.transportFailure
        }
        try Task.checkCancellation()
        guard result.0 == 200 else { throw OpenRouterError.gatewayStatus(result.0) }
        return result.1
    }
}
