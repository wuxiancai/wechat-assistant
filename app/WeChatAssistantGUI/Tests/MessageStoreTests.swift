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

    func testClearRemovesOnlyCurrentAccountsSavedCursor() async throws {
        let suiteName = "MessageStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = MessageStore(suiteName: suiteName)

        await store.configure(account: "a")
        _ = await store.merge([sampleMessage(time: 10, sequence: 1, text: "fixture-a")], forAccount: "a")
        await store.configure(account: "b")
        _ = await store.merge([sampleMessage(time: 20, sequence: 2, text: "fixture-b")], forAccount: "b")
        await store.configure(account: "a")
        await store.clear()

        XCTAssertNil(defaults.data(forKey: "cursor.a"))
        let reloaded = MessageStore(suiteName: suiteName)
        await reloaded.configure(account: "a")
        let cleared = await reloaded.cursorSnapshot()
        XCTAssertEqual(cleared.account, "a")
        XCTAssertEqual(cleared.lastMessageTime, 0)
        XCTAssertEqual(cleared.lastReconciledTime, 0)
        XCTAssertTrue(cleared.seenIDs.isEmpty)
        await reloaded.configure(account: "b")
        let preserved = await reloaded.cursorSnapshot()
        XCTAssertEqual(preserved.lastMessageTime, 20)
    }

    func testOldAccountUpdatesAreRejected() async {
        let suiteName = "MessageStoreTests.\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName) }
        let store = MessageStore(suiteName: suiteName)
        await store.configure(account: "b")
        let result = await store.merge(
            [sampleMessage(time: 10, sequence: 1, text: "old-account-fixture")],
            forAccount: "a"
        )
        await store.markReconciled(10, forAccount: "a")
        let cursor = await store.cursorSnapshot()
        XCTAssertTrue(result.isEmpty)
        XCTAssertEqual(cursor.lastMessageTime, 0)
        XCTAssertEqual(cursor.lastReconciledTime, 0)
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
