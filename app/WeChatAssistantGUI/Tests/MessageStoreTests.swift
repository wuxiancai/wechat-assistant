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

    func testSameBaseWxidDirectoriesUseSeparateCursorsAndDeduplication() async throws {
        let suiteName = "MessageStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let first = MessageStore(suiteName: suiteName)
        let second = MessageStore(suiteName: suiteName)
        await first.configure(account: "wxid_shared_aaaa")
        await second.configure(account: "wxid_shared_bbbb")

        let message = sampleMessage(time: 100, sequence: 1, text: "shared-content")
        let firstFresh = await first.merge([message])
        let secondFresh = await second.merge([message])
        XCTAssertEqual(firstFresh.count, 1)
        XCTAssertEqual(secondFresh.count, 1)

        await first.markReconciled(150)
        await second.markReconciled(175)

        let reloadedFirst = MessageStore(suiteName: suiteName)
        let reloadedSecond = MessageStore(suiteName: suiteName)
        await reloadedFirst.configure(account: "wxid_shared_aaaa")
        await reloadedSecond.configure(account: "wxid_shared_bbbb")
        let firstCursor = await reloadedFirst.cursorSnapshot()
        let secondCursor = await reloadedSecond.cursorSnapshot()
        XCTAssertEqual(firstCursor.lastMessageTime, 100)
        XCTAssertEqual(secondCursor.lastMessageTime, 100)
        XCTAssertEqual(firstCursor.lastReconciledTime, 150)
        XCTAssertEqual(secondCursor.lastReconciledTime, 175)
        XCTAssertEqual(firstCursor.seenIDs.count, 1)
        XCTAssertEqual(secondCursor.seenIDs.count, 1)
    }

    func testCatchUpDoesNotTrustStaleReconciledTimeBeforeInitialLoadCompletes() {
        let now: Int64 = 1_800_000_000
        let lastMessage = now - 7 * 3_600

        XCTAssertEqual(
            TimelineSyncPolicy.catchUpSince(
                now: now,
                lastMessageTime: lastMessage,
                lastReconciledTime: now,
                initialLoadComplete: false
            ),
            lastMessage - 60
        )
        XCTAssertEqual(
            TimelineSyncPolicy.catchUpSince(
                now: now,
                lastMessageTime: lastMessage,
                lastReconciledTime: now,
                initialLoadComplete: true
            ),
            now - 60
        )
        XCTAssertEqual(
            TimelineSyncPolicy.catchUpSince(
                now: now,
                lastMessageTime: 0,
                lastReconciledTime: now,
                initialLoadComplete: false
            ),
            now - 86_400
        )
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
