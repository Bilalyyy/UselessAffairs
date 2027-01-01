import Vapor

struct SiteMapViewController: RouteCollection {
    let origin: PublicOrigin
    let records: any PublicRecordIndex

    func boot(routes: any RoutesBuilder) throws {
        routes.get("robots.txt") { _ in
            "User-agent: *\nAllow: /\nSitemap: \(origin.value)/sitemap.xml\n"
        }
        routes.get("sitemap.xml", use: index)
    }

    private func index(_ request: Request) async throws -> Response {
        // One file covers over fifty years of daily pairs. Keep queries and
        // output bounded even if a future import adds many historical records.
        let limit = 20_000
        let days = try await records.consultationDays(limit: limit)
        let publications = try await records.publicationIDs(limit: limit)
        var paths = ["/", "/briefing", "/decrees", "/treasury", "/legal"]
        // Once a ballot exists, /consultations is an alias for the latest day.
        if days.isEmpty { paths.append(SiteSection.consultations.rawValue) }
        paths += days.map(PublicRecordPath.consultation)
        paths += publications.map(PublicRecordPath.decree)
        // Only literal paths and integer IDs are used, never titles or query strings.
        let links = paths.map { path in
            "<url><loc>\(origin.value)\(path)</loc></url>"
        }.joined(separator: "\n")
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
        \(links)
        </urlset>
        """
        var headers = HTTPHeaders()
        headers.contentType = HTTPMediaType(type: "application", subType: "xml")
        headers.cacheControl = .init(maxAge: 300)
        return Response(status: .ok, headers: headers, body: .init(string: xml))
    }
}
