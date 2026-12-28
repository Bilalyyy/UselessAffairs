import Foundation

struct BufferDraftDestination: DraftDestination {
    let channelID: String
    private let gateway: SpriteGateway
    private let transport: SpriteTransport

    init(channelID: String, discovery: String, transport: SpriteTransport) throws {
        guard channelID.wholeMatch(of: /[a-f0-9]{24}/) != nil else {
            throw CommunicationError.invalidConfiguration
        }
        self.channelID = channelID
        gateway = try SpriteGateway(discovery: discovery, provider: .buffer)
        self.transport = transport
    }

    private struct Response<Payload: Decodable>: Decodable {
        struct Failure: Decodable {}
        let data: Payload?
        let errors: [Failure]?
    }

    private struct PageCheck: Decodable {
        struct Channel: Decodable {
            let id: String
            let service: String
            let type: String
            let isDisconnected: Bool
            let isLocked: Bool
        }
        let channel: Channel
    }

    private struct Creation: Decodable {
        struct Result: Decodable {
            struct Post: Decodable {
                let id: String
                let channelId: String
                let status: String
                let dueAt: String?
                let sentAt: String?
            }
            let post: Post?
        }
        let createPost: Result
    }

    func verifyPage() async throws {
        let result: PageCheck = try await perform("""
            query VerifyPage($channel: ChannelId!) {
              channel(input: {id: $channel}) { id service type isDisconnected isLocked }
            }
            """, variables: ["channel": channelID])
        let page = result.channel
        guard page.id == channelID, page.service == "linkedin", page.type == "page",
              !page.isDisconnected, !page.isLocked else { throw CommunicationError.invalidChannel }
    }

    // Buffer requires a queue mode even for an unscheduled draft. The safety flag
    // is part of the fixed document, never supplied by configuration or model text.
    private static let draftMutation = """
        mutation DraftNotice($channel: ChannelId!, $text: String!) {
          createPost(input: {
            channelId: $channel, text: $text, schedulingType: automatic,
            mode: addToQueue, saveToDraft: true
          }) {
            ... on PostActionSuccess { post { id channelId status dueAt sentAt } }
          }
        }
        """

    func saveDraft(_ text: String) async throws -> String {
        let result: Creation = try await perform(Self.draftMutation, variables: ["channel": channelID, "text": text])
        guard let post = result.createPost.post, post.status == "draft", post.channelId == channelID,
              post.dueAt == nil, post.sentAt == nil,
              post.id.wholeMatch(of: /[a-f0-9]{24}/) != nil else { throw CommunicationError.unconfirmedDraft }
        return post.id
    }

    private func perform<T: Decodable>(_ query: String, variables: [String: String]) async throws -> T {
        let body = try Self.requestBody(query: query, variables: variables)
        let data = try await transport.post(body, to: gateway, timeout: .seconds(8))
        // GraphQL can return partial data and errors together with HTTP 200.
        guard let response = try? JSONDecoder().decode(Response<T>.self, from: data),
              response.errors?.isEmpty != false, let payload = response.data else {
            throw ConnectorError.invalidResponse
        }
        return payload
    }

    private static func requestBody(query: String, variables: [String: String]) throws -> Data {
        struct Request: Encodable {
            let query: String
            let variables: [String: String]
        }
        let data = try JSONEncoder().encode(Request(query: query, variables: variables))
        guard data.count <= 16_384 else { throw ConnectorError.requestTooLarge }
        return data
    }
}
