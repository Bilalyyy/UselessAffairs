import Vapor

enum SessionLayout: StorageKey {
    typealias Value = Bool
}

private struct SessionPage<Model: Encodable & Sendable>: Encodable, Sendable {
    let model: Model

    private enum Keys: CodingKey { case sessionMode }

    func encode(to encoder: any Encoder) throws {
        try model.encode(to: encoder)
        var layout = encoder.container(keyedBy: Keys.self)
        try layout.encode(true, forKey: .sessionMode)
    }
}

extension Request {
    /// The shared layout only needs local scripts and styles. Page-specific
    /// capabilities stay opt-in, even when displaying model-generated text.
    enum PageCapability: Equatable {
        case images
        case forms
        case localRequests
        case media
        case mediaFile(url: String)
        case recording(origin: String)
    }

    func renderPage(
        _ template: String, _ model: some Encodable & Sendable, allowing capabilities: PageCapability...
    ) async throws -> Response {
        let sessions = application.storage[SessionLayout.self] == true
        let page = try await sessions
            ? view.render(template, SessionPage(model: model))
            : view.render(template, model)
        let response = try await page.encodeResponse(for: self)
        var policy = [
            "default-src 'none'", "base-uri 'none'", "frame-ancestors 'none'",
            "style-src 'self'", "script-src 'self'",
            capabilities.contains(.forms) ? "form-action 'self'" : "form-action 'none'"
        ]
        // A published film can grant playback of one exact file without
        // granting script access or trusting every object in its bucket.
        var media = capabilities.contains(.media) ? ["'self'"] : []
        for case let .mediaFile(url) in capabilities { media.append(url) }
        if !media.isEmpty { policy.append("media-src " + media.joined(separator: " ")) }
        if capabilities.contains(.images) { policy.append("img-src 'self'") }
        var connections = ["connect-src 'self'"]
        for case let .recording(origin) in capabilities { connections.append(origin) }
        if sessions || capabilities.contains(.localRequests) || connections.count > 1 {
            policy.append(connections.joined(separator: " "))
        }
        response.headers.replaceOrAdd(name: "Content-Security-Policy", value: policy.joined(separator: "; "))
        response.headers.replaceOrAdd(name: "X-Content-Type-Options", value: "nosniff")
        return response
    }
}
