import AsyncHTTPClient
import Foundation
import NIOCore
import NIOHTTP1
import Testing
@testable import UselessAffairs

struct BufferDestinationTests {
    private static let channel = "112233445566778899aabbcc"
    private static let draft = "ffeeddccbbaa998877665544"
    private static let endpoint = "http://sprite.internal/v1/gateway/custom_api/test-id"
    private static let discovery = """
        {"match":"connected","connector":{
          "provider":"custom_api","upstream_host":"api.buffer.com",
          "gateway_base_url":"\(endpoint)","base_api_url":"https://api.buffer.com",
          "provider_info":{"base_api_url":"https://api.buffer.com","auth_method":"header","auth_header_prefix":"Bearer"}
        }}
        """

    private func destination(reply: String) throws -> BufferDestination {
        try BufferDestination(channelID: Self.channel, discovery: Self.discovery, transport: .init { _, _ in
            (200, Data(reply.utf8))
        })
    }

    @Test func acceptsOnlyTheExpectedGatewayAndAnExplicitChannel() throws {
        let unused = SpriteTransport { _, _ in Issue.record("Unexpected request"); return (500, Data()) }
        for id in ["", "first", "123", Self.channel + "/path"] {
            #expect(throws: CommunicationError.invalidConfiguration) {
                try BufferDestination(channelID: id, discovery: Self.discovery, transport: unused)
            }
        }
        for (field, replacement) in [
            ("connected", "restricted"), ("api.buffer.com", "api.buffer.com.example.org"),
            ("https://api.buffer.com", "https://api.buffer.com/path"), ("Bearer", "Basic"),
            ("sprite.internal", "sprite.internal.example.org"), ("test-id", "test-id/other"),
            ("custom_api", "buffer")
        ] {
            let changed = Self.discovery.replacingOccurrences(of: field, with: replacement)
            #expect(throws: ConnectorError.self) {
                try BufferDestination(channelID: Self.channel, discovery: changed, transport: unused)
            }
        }
        #expect(throws: ConnectorError.self) { try SpriteGateway(discovery: Self.discovery) }
    }

    @Test func draftMutationAlwaysSavesADraftAndKeepsTextOutOfTheDocument() async throws {
        let text = "An inquiry into \"quotes\".\n}) { shareNow } #"
        let adapter = try BufferDestination(channelID: Self.channel, discovery: Self.discovery, transport: .init { request, timeout in
            #expect(request.url == Self.endpoint)
            #expect(request.method == .POST)
            #expect(request.headers.first(name: "Authorization") == nil)
            #expect(request.headers.first(name: "Content-Type") == "application/json")
            #expect(timeout == .seconds(8))
            var body = Data()
            for try await chunk in try #require(request.body) { body.append(contentsOf: chunk.readableBytesView) }
            let payload = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
            let query = try #require(payload["query"] as? String)
            let variables = try #require(payload["variables"] as? [String: String])
            #expect(variables["channel"] == Self.channel)
            if query.contains("query VerifyPage") {
                #expect(variables["text"] == nil)
                let reply = """
                    {"data":{"channel":{"id":"\(Self.channel)","service":"linkedin","type":"page","isDisconnected":false,"isLocked":false}}}
                    """
                return (200, Data(reply.utf8))
            }
            #expect(variables["text"] == text)
            #expect(query.contains("saveToDraft: true"))
            #expect(!query.contains("shareNow"))
            #expect(!query.contains("dueAt:"))
            #expect(query.contains("dueAt sentAt"))
            let reply = """
                {"data":{"createPost":{"post":{"id":"\(Self.draft)","status":"draft","channelId":"\(Self.channel)","dueAt":null,"sentAt":null}}}}
                """
            return (200, Data(reply.utf8))
        })
        try await adapter.verifyPage()
        #expect(try await adapter.deliver(text, mode: .draft) == Self.draft)
    }

    @Test func rejectsPersonalProfilesMismatchedPagesAndUnavailableChannels() async throws {
        let valid = """
            {"data":{"channel":{"id":"\(Self.channel)","service":"linkedin","type":"page","isDisconnected":false,"isLocked":false}}}
            """
        for (field, replacement) in [
            (Self.channel, Self.draft), ("linkedin", "bluesky"), ("page", "profile"),
            ("isLocked\":false", "isLocked\":true"), ("isDisconnected\":false", "isDisconnected\":true")
        ] {
            let adapter = try destination(reply: valid.replacingOccurrences(of: field, with: replacement))
            await #expect(throws: CommunicationError.invalidChannel) { try await adapter.verifyPage() }
        }
    }

    @Test func rejectsPartialErrorsWrongChannelAndAnythingButADraft() async throws {
        let valid = """
            {"data":{"createPost":{"post":{"id":"\(Self.draft)","status":"draft","channelId":"\(Self.channel)","dueAt":null,"sentAt":null}}}}
            """
        for (field, replacement) in [
            (Self.channel, Self.draft), ("draft", "scheduled"), ("draft", "sent"), (Self.draft, ""),
            (#""dueAt":null"#, #""dueAt":"2027-01-01T00:00:00Z""#),
            (#""sentAt":null"#, #""sentAt":"2027-01-01T00:00:00Z""#)
        ] {
            let adapter = try destination(reply: valid.replacingOccurrences(of: field, with: replacement))
            await #expect(throws: CommunicationError.unconfirmedDelivery) { try await adapter.deliver("Notice", mode: .draft) }
        }
        let partial = String(valid.dropLast()) + #","errors":[{"message":"private diagnostic"}]}"#
        let adapter = try destination(reply: partial)
        await #expect(throws: ConnectorError.invalidResponse) { try await adapter.deliver("Notice", mode: .draft) }
    }

    @Test func publicSubmissionUsesImmediateDeliveryAndBoundText() async throws {
        let text = "Quoted material: \"}) { saveToDraft }\""
        let transport = SpriteTransport { request, _ in
            var body = Data()
            for try await chunk in try #require(request.body) { body.append(contentsOf: chunk.readableBytesView) }
            let payload = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
            let query = try #require(payload["query"] as? String)
            #expect(query.contains("mode: shareNow"))
            #expect(query.contains("schedulingType: automatic"))
            #expect(!query.contains("saveToDraft"))
            #expect(payload["variables"] as? [String: String] == ["channel": Self.channel, "text": text])
            return (200, Data("""
                {"data":{"createPost":{"post":{"id":"\(Self.draft)","channelId":"\(Self.channel)",
                "status":"sending","shareMode":"shareNow","schedulingType":"automatic"}}}}
                """.utf8))
        }
        let adapter = try BufferDestination(channelID: Self.channel, discovery: Self.discovery, transport: transport)
        #expect(try await adapter.deliver(text, mode: .publish) == Self.draft)
    }

    @Test func publicDeliveryRejectsUnexpectedStatusesAndDestinations() async throws {
        let valid = """
            {"data":{"createPost":{"post":{"id":"\(Self.draft)","channelId":"\(Self.channel)",
            "status":"sent","shareMode":"shareNow","schedulingType":"automatic"}}}}
            """
        for (field, replacement) in [
            (Self.channel, Self.draft), ("sent", "draft"), ("sent", "error"), ("sent", "needs_approval"),
            ("automatic", "notification"), ("shareNow", "addToQueue")
        ] {
            let adapter = try destination(reply: valid.replacingOccurrences(of: field, with: replacement))
            await #expect(throws: CommunicationError.unconfirmedDelivery) {
                try await adapter.deliver("Notice", mode: .publish)
            }
        }
    }

    @Test func publicCheckRequiresTheExactUnauthenticatedRecord() async throws {
        let origin = try #require(PublicOrigin("https://ministry.example.org"))
        let url = origin.value + "/decrees/2"
        let page = Data(#"<link rel="canonical" href="\#(url)">"#.utf8)
        let check = PublicRecordCheck { request, _ in
            #expect(request.method == .GET)
            #expect(request.url == url)
            #expect(request.headers.isEmpty)
            return (200, page)
        }
        try await check.verify(origin, .decree(publicationID: 2))
        for (status, body) in [(401, page), (302, page), (200, Data("login".utf8)), (200, page)] {
            let blocked = PublicRecordCheck { _, _ in (status, body) }
            await #expect(throws: CommunicationError.inaccessibleRecord) {
                try await blocked.verify(origin, .decree(publicationID: status == 200 ? 3 : 2))
            }
        }
    }
}
