import XCTest
@testable import WeChatAssistantGUI

final class MessageStoreTests: XCTestCase {
    func testDeduplicationAndCursorPersistence() async throws {
        let suiteName = "MessageStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = MessageStore(suiteName: suiteName)
        await store.configure(account: "wxid_me")
        let message = sampleMessage(time: 100, sequence: 10, text: "你好")
        let first = await store.merge([message, message])
        XCTAssertEqual(first.count, 1)
        let second = await store.merge([message])
        XCTAssertTrue(second.isEmpty)
        await store.markReconciled(200)

        let reloaded = MessageStore(suiteName: suiteName)
        await reloaded.configure(account: "wxid_me")
        let cursor = await reloaded.cursorSnapshot()
        XCTAssertEqual(cursor.lastMessageTime, 100)
        XCTAssertEqual(cursor.lastReconciledTime, 200)
        XCTAssertEqual(cursor.seenIDs.count, 1)
    }

    func testAccountSwitchUsesSeparateCursor() async throws {
        let suiteName = "MessageStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = MessageStore(suiteName: suiteName)
        await store.configure(account: "a")
        _ = await store.merge([sampleMessage(time: 10, sequence: 1, text: "a")])
        await store.configure(account: "b")
        let cursor = await store.cursorSnapshot()
        XCTAssertEqual(cursor.lastMessageTime, 0)
    }

    private func sampleMessage(time: Int64, sequence: Int64, text: String) -> TimelineMessage {
        TimelineMessage(
            sortSeq: sequence,
            serverID: sequence,
            msgType: 1,
            subType: 0,
            sender: "wxid_friend",
            senderDisplayName: "好友",
            talker: "wxid_friend",
            talkerDisplayName: "好友",
            createTime: time,
            status: 0,
            direction: .incoming,
            snippet: text
        )
    }
}
