import Vapor

/// A public origin is an operator decision. Never derive canonical URLs
/// or the sitemap from the request Host or forwarded headers.
struct PublicOrigin: Sendable {
    let value: String

    init?(_ raw: String) {
        guard let parts = URLComponents(string: raw), parts.scheme == "https",
              let host = parts.host, host.contains("."), host.utf8.count <= 253,
              host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ label in
                  (1...63).contains(label.count) && label.first != "-" && label.last != "-"
                    && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
              }), raw == "https://" + host || raw == "https://" + host + "/" else { return nil }
        value = "https://" + host.lowercased()
    }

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
