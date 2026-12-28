import Vapor

extension PublicOrigin {
    static let configured = Environment.get("PUBLIC_SITE_ORIGIN").flatMap(PublicOrigin.init)
}

struct PageMetadata: Encodable, Sendable {
    let title: String
    let description: String
    let canonical: String
    let absoluteURL: String?
    let type: String

    init(
        _ title: String, description: String, path: String, article: Bool = false,
        origin: PublicOrigin? = .configured
    ) {
        self.title = title
        self.description = description
        absoluteURL = origin.map { $0.value + path }
        canonical = absoluteURL ?? path
        type = article ? "article" : "website"
    }
}
