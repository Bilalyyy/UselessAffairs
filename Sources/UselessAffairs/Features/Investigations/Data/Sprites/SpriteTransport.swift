import AsyncHTTPClient
import Foundation
import NIOCore
import NIOHTTP1

struct SpriteTransport: Sendable {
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

    func post(_ body: Data, to connector: SpriteGateway, timeout: Duration) async throws -> Data {
        var request = HTTPClientRequest(url: connector.endpoint)
        request.method = .POST
        request.headers.add(name: "Content-Type", value: "application/json")
        request.body = .bytes(Array(body))
        return try await execute(request, timeout: timeout)
    }

    func usage(for gateway: SpriteGateway, timeout: Duration) async throws -> Data {
        guard gateway.provider == .tavily else { throw ConnectorError.unsupportedGateway }
        let root = gateway.endpoint.dropLast("/search".count)
        return try await execute(HTTPClientRequest(url: root + "/usage"), timeout: timeout)
    }

    private func execute(_ request: HTTPClientRequest, timeout: Duration) async throws -> Data {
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
            throw ConnectorError.transportFailure
        }
        try Task.checkCancellation()
        guard result.0 == 200 else { throw ConnectorError.gatewayStatus(result.0) }
        guard result.1.count <= 65_536 else { throw ConnectorError.invalidResponse }
        return result.1
    }
}
