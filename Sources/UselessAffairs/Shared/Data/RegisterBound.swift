import Fluent

extension QueryBuilder where Model.IDValue == Int {
    /// Pin the highest eligible ID before counting an append-only register.
    /// Resolve against a copy so the page query keeps its own projection and ordering.
    func registerBound(through: Int?) async throws -> (id: Int, hasNewer: Bool)? {
        guard let through else {
            guard let latest = try await copy().max(\._$id) else { return nil }
            return (latest, false)
        }
        // IDs can have gaps. Validate the exact anchor and look one record ahead
        // for the link back to the latest entries in the same read.
        let anchors = try await copy().field(\._$id).filter(\._$id >= through)
            .sort(\._$id, .ascending).limit(2).all()
        guard anchors.first?.id == through else { return nil }
        return (through, anchors.count > 1)
    }
}
