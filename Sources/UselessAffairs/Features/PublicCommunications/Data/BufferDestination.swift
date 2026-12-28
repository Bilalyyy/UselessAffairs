import Foundation

struct BufferDestination: CommunicationDestination {
    let channelID: String
    private let gateway: SpriteGateway
    private let transport: SpriteTransport

    static func validChannelID(_ value: String) -> Bool {
        value.wholeMatch(of: /[a-f0-9]{24}/) != nil
    }

    init(channelID: String, discovery: String, transport: SpriteTransport) throws {
        guard Self.validChannelID(channelID) else {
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
                let shareMode: String?
                let schedulingType: String?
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

    private static let publishMutation = """
        mutation PublishNotice($channel: ChannelId!, $text: String!) {
          createPost(input: {
            channelId: $channel, text: $text, schedulingType: automatic, mode: shareNow
          }) {
            ... on PostActionSuccess { post { id channelId status shareMode schedulingType } }
          }
        }
        """

    func deliver(_ text: String, mode: CommunicationMode) async throws -> String {
        let mutation = mode == .draft ? Self.draftMutation : Self.publishMutation
        let result: Creation = try await perform(mutation, variables: ["channel": channelID, "text": text])
        guard let post = result.createPost.post, post.channelId == channelID,
              post.id.wholeMatch(of: /[a-f0-9]{24}/) != nil else { throw CommunicationError.unconfirmedDelivery }
        switch mode {
        case .draft:
            guard post.status == "draft", post.dueAt == nil, post.sentAt == nil else {
                throw CommunicationError.unconfirmedDelivery
            }
        case .publish:
            // Acceptance is asynchronous. Only LinkedIn can confirm final visibility.
            guard post.shareMode == "shareNow", post.schedulingType == "automatic",
                  ["scheduled", "sending", "sent"].contains(post.status) else {
                throw CommunicationError.unconfirmedDelivery
            }
        }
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
