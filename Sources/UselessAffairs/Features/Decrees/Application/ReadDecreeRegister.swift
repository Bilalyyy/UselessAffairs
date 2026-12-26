struct ReadDecreeRegister: Sendable {
    let reader: any PublishedDecreeReader

    func callAsFunction() async throws -> [PublishedDecree] {
        try await reader.latest(limit: 20)
    }
}
