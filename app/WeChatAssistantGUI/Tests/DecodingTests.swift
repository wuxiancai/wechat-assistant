import XCTest
@testable import WeChatAssistantGUI

final class DecodingTests: XCTestCase {
    func testHealthTimelineAndSearchDecode() throws {
        let health = try APIClient.decode(
            HealthResponse.self,
            from: Data(
                """
                {"ready":true,"current_account":{"wxid":"wxid_me","name":"我"},"capabilities":["timeline_filters"]}
                """.utf8
            )
        )
        XCTAssertTrue(health.ready)
        XCTAssertEqual(health.currentAccount?.name, "我")

        let timeline = try APIClient.decode(
            TimelineEnvelope.self,
            from: Data(
                """
                {"items":[\(messageJSON)],"paging":{"limit":1,"offset":0,"returned":1,"has_more":false,"total":1},"stats":{}}
                """.utf8
            )
        )
        XCTAssertEqual(timeline.items.count, 1)
        XCTAssertEqual(timeline.items[0].direction, .incoming)

        let search = try APIClient.decode(
            SearchEnvelope.self,
            from: Data(
                """
                {"items":[\(searchJSON)],"paging":{"limit":1,"offset":0,"returned":1,"has_more":false,"total":1},"stats":{}}
                """.utf8
            )
        )
        XCTAssertEqual(search.items[0].talkerDisplayName, "好友")
        XCTAssertEqual(search.items[0].timelineMessage.snippet, "你好")
    }

    func testMessageIdentityIsStableAndContentSpecific() {
        let first = makeMessage(snippet: "你好")
        let second = makeMessage(snippet: "你好")
        let changed = makeMessage(snippet: "不同")
        XCTAssertEqual(first.id, second.id)
        XCTAssertNotEqual(first.id, changed.id)
        XCTAssertEqual(first.id.count, 64)
    }

    func testMessageFilter() {
        let privateMessage = makeMessage(talker: "wxid_friend", isGroup: false)
        let groupMessage = makeMessage(talker: "team@chatroom", isGroup: true)
        var filter = MessageFilter(scope: .group)
        XCTAssertEqual(filter.apply(to: [privateMessage, groupMessage]), [groupMessage])

        filter = MessageFilter(type: .text, localQuery: "你好")
        XCTAssertEqual(filter.apply(to: [privateMessage, groupMessage]).count, 2)

        filter.localQuery = "不存在"
        XCTAssertTrue(filter.apply(to: [privateMessage, groupMessage]).isEmpty)
    }

    func testBackendMetadataMatchesRepositoryPin() throws {
        let testsDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let versionURL = testsDirectory
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("backend/version.json")
        let metadata = try JSONDecoder().decode(
            BackendMetadata.self,
            from: Data(contentsOf: versionURL)
        )
        XCTAssertEqual(metadata.version, "0.7.4")
        XCTAssertEqual(metadata.binarySHA256.count, 64)
    }

    private func makeMessage(
        talker: String = "wxid_friend",
        isGroup: Bool = false,
        snippet: String = "你好"
    ) -> TimelineMessage {
        TimelineMessage(
            sortSeq: 10,
            serverID: 20,
            msgType: 1,
            subType: 0,
            sender: talker,
            senderDisplayName: isGroup ? "群友" : "好友",
            talker: talker,
            talkerDisplayName: isGroup ? "群聊" : "好友",
            createTime: 1_800_000_000,
            status: 0,
            direction: .incoming,
            snippet: snippet
        )
    }

    private var messageJSON: String {
        """
        {"sort_seq":10,"server_id":20,"msg_type":1,"sub_type":0,"sender":"wxid_friend","sender_display_name":"好友","talker":"wxid_friend","talker_display_name":"好友","create_time":1800000000,"status":0,"direction":"incoming","snippet":"你好"}
        """
    }

    private var searchJSON: String {
        """
        {"server_id":20,"talker":"wxid_friend","talker_display_name":"好友","sender":"wxid_friend","sender_display_name":"好友","direction":"incoming","create_time":1800000000,"sort_seq":10,"msg_type":1,"sub_type":0,"snippet":"你好","hit_type":"message"}
        """
    }
}
