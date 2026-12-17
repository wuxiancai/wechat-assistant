import AppKit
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

    func testLocalHTTPPolicyRejectsOtherOrigins() throws {
        for value in [
            "https://example.invalid/",
            "http://127.0.0.1:9099/",
            "http://127.0.0.1:9200/",
            "http://127.0.0.1.example.invalid:9100/",
            "http://user@127.0.0.1:9100/",
        ] {
            XCTAssertFalse(LocalHTTPPolicy.permits(try XCTUnwrap(URL(string: value))))
        }
        for value in [
            "http://127.0.0.1:9100/",
            "http://127.0.0.1:9101/",
            "http://127.0.0.1:9199/",
        ] {
            XCTAssertTrue(LocalHTTPPolicy.permits(try XCTUnwrap(URL(string: value))))
        }
    }

    func testBackendStatusDecodeSupportsMultipleAccounts() throws {
        let status = try APIClient.decode(
            BackendStatusResponse.self,
            from: Data(
                """
                {
                  "wechat_running": true,
                  "wechat_pids": [101, 202],
                  "wechat_version": "4.2.1",
                  "accounts": [
                    {
                      "account_id": "wxid_a_1111",
                      "base_wxid": "wxid_a",
                      "display_name": "账号 A",
                      "has_key": true,
                      "has_data_key": false,
                      "enc_key_count": 3,
                      "last_activity": 1800000100,
                      "is_active": true
                    },
                    {
                      "account_id": "wxid_b_2222",
                      "base_wxid": "wxid_b",
                      "display_name": null,
                      "has_key": false,
                      "has_data_key": false,
                      "enc_key_count": 0,
                      "last_activity": 1800000200,
                      "is_active": false
                    }
                  ]
                }
                """.utf8
            )
        )
        XCTAssertEqual(status.processCount, 2)
        XCTAssertEqual(status.activeAccountCount, 1)
        XCTAssertEqual(status.accounts.map(\.accountID), ["wxid_a_1111", "wxid_b_2222"])
        XCTAssertTrue(status.accounts[0].isActive)
        XCTAssertEqual(status.accounts[0].accountInfo.wxid, "wxid_a")
        XCTAssertFalse(status.accounts[1].isActive)
    }

    func testDecodeErrorDoesNotExposeInputContents() {
        let syntheticPrivateValue = "PRIVATE_FIXTURE"
        let invalid = Data("""
        {"ready":"\(syntheticPrivateValue)","capabilities":[]}
        """.utf8)
        XCTAssertThrowsError(try APIClient.decode(HealthResponse.self, from: invalid)) { error in
            XCTAssertEqual(error.localizedDescription, "本机服务返回的数据格式无效。")
            XCTAssertFalse(error.localizedDescription.contains(syntheticPrivateValue))
        }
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

    func testSearchQueryRequiresAllCommaConditionsAndNormalizesWhitespace() {
        let text = "深圳现货找\n成品 MT 16G 2RX4 2666 REG\n靓货报数"
        XCTAssertTrue(SearchQuery.matches(text, query: "mt 16g 2rx4 2666 reg"))
        XCTAssertTrue(SearchQuery.matches(text, query: "2666, REG"))
        XCTAssertTrue(SearchQuery.matches(text, query: "深圳，2666"))
        XCTAssertFalse(SearchQuery.matches(text, query: "2666, 760"))

        let message = makeMessage(snippet: text)
        var filter = MessageFilter(scope: .privateChat, localQuery: "2666,760")
        XCTAssertTrue(filter.apply(to: [message]).isEmpty)

        filter.localQuery = "mt 16g 2rx4 2666 reg，深圳"
        XCTAssertEqual(filter.apply(to: [message]), [message])
    }

    func testMessageKeywordFilterSupportsAnyAndAll() {
        var keywordFilter = MessageKeywordFilter(
            mode: .any,
            conditions: ["出售/销售", "DDR5", "价格:2", "深圳"]
        )
        XCTAssertEqual(keywordFilter.activeCount, 4)
        XCTAssertTrue(keywordFilter.matches("深圳现货 DDR5，欢迎销售"))
        XCTAssertTrue(keywordFilter.matches("出售 DDR5 64G"))
        XCTAssertFalse(keywordFilter.matches("北京 DDR4 求购"))

        keywordFilter.mode = .all
        XCTAssertTrue(keywordFilter.matches("出售 DDR5 价格:2 深圳现货"))
        XCTAssertFalse(keywordFilter.matches("出售 DDR5 深圳现货"))
    }

    func testMessageKeywordFilterNormalizesWhitespaceAndRequiresAllWords() {
        let filter = MessageKeywordFilter(
            mode: .any,
            conditions: ["32G 2R4 2400", "", "", ""],
            groupOnly: true
        )
        let multiline = makeMessage(
            talker: "team@chatroom",
            isGroup: true,
            snippet: "6XX 找 SK 32G\n2R4\n2400 AFR 批量包测"
        )
        let reordered = makeMessage(
            talker: "team@chatroom",
            isGroup: true,
            snippet: "2400 现货 32G 2R4"
        )
        let partial = makeMessage(
            talker: "team@chatroom",
            isGroup: true,
            snippet: "32G 2R4 包测"
        )

        XCTAssertTrue(filter.matches(message: multiline))
        XCTAssertTrue(filter.matches(message: reordered))
        XCTAssertFalse(filter.matches(message: partial))
    }

    func testMessageKeywordFilterCanLimitToGroups() {
        let privateMessage = makeMessage(snippet: "深圳出售 DDR5 64G")
        let groupMessage = makeMessage(
            talker: "team@chatroom",
            isGroup: true,
            snippet: "深圳出售 DDR5 64G"
        )
        let keywordFilter = MessageKeywordFilter(
            mode: .any,
            conditions: ["深圳", "", "", ""],
            groupOnly: true
        )

        XCTAssertFalse(keywordFilter.matches(message: privateMessage))
        XCTAssertTrue(keywordFilter.matches(message: groupMessage))
        XCTAssertTrue(MessageKeywordFilter().matches(message: privateMessage))
    }

    func testMessageKeywordFilterUsesMessageBodyNotGroupName() {
        let message = makeMessage(
            talker: "shenzhen-group@chatroom",
            isGroup: true,
            snippet: "北京求购 DDR4"
        )
        let filter = MessageKeywordFilter(
            mode: .any,
            conditions: ["深圳", "", "", ""],
            groupOnly: true
        )
        XCTAssertFalse(filter.matches(message: message))
    }

    func testLegacyKeywordFilterDecodeDefaultsToGroupsOnly() throws {
        let data = Data(
            """
            {"mode":"all","conditions":["出售","DDR5","价格:2","深圳"]}
            """.utf8
        )
        let filter = try JSONDecoder().decode(MessageKeywordFilter.self, from: data)
        XCTAssertTrue(filter.groupOnly)
        XCTAssertEqual(filter.conditions.count, 4)
    }

    func testMessageFilterAppliesKeywordGroups() {
        let matching = makeMessage(
            talker: "team@chatroom",
            isGroup: true,
            snippet: "深圳出售 DDR5 64G，价格:2XXXX"
        )
        let missing = makeMessage(
            talker: "team@chatroom",
            isGroup: true,
            snippet: "北京求购 DDR4"
        )
        let filter = MessageFilter(
            keywordFilter: MessageKeywordFilter(
                mode: .all,
                conditions: ["出售/销售", "DDR5", "价格:2", "深圳"]
            )
        )
        XCTAssertEqual(filter.apply(to: [matching, missing]), [matching])
    }

    func testMessageKeywordFilterPersistenceRoundTrip() throws {
        let suiteName = "MessageKeywordFilterTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer {
            defaults.removePersistentDomain(forName: suiteName)
        }
        let expected = MessageKeywordFilter(
            mode: .all,
            conditions: ["出售/销售", "DDR5", "价格:2", "深圳"]
        )

        MessageKeywordFilterStore.save(expected, defaults: defaults)

        XCTAssertEqual(MessageKeywordFilterStore.load(defaults: defaults), expected)
    }

    func testMessagePresentationSortsNewerTimeAndSequenceFirst() {
        let newest = makeMessage(snippet: "newest", time: 12, sequence: 1)
        let sameTimeEarlier = makeMessage(snippet: "earlier", time: 11, sequence: 9)
        let sameTimeLater = makeMessage(snippet: "later", time: 11, sequence: 10)
        XCTAssertEqual(
            MessagePresentation.newestFirst([sameTimeEarlier, sameTimeLater, newest]),
            [newest, sameTimeLater, sameTimeEarlier]
        )
    }

    func testRepeatedTextFromSameSenderIsDeduplicatedKeepingNewest() {
        let older = makeMessage(
            talker: "group-a@chatroom",
            isGroup: true,
            snippet: "2XX 找 SK 16G\n2R4 2133 MFR 包测",
            time: 100,
            sequence: 1,
            sender: "wxid_seller"
        )
        let newer = makeMessage(
            talker: "group-b@chatroom",
            isGroup: true,
            snippet: "2XX   找 SK 16G 2R4 2133 MFR 包测",
            time: 200,
            sequence: 2,
            sender: "wxid_seller"
        )
        let otherSender = makeMessage(
            talker: "group-a@chatroom",
            isGroup: true,
            snippet: older.snippet,
            time: 150,
            sequence: 3,
            sender: "wxid_other"
        )
        let differentText = makeMessage(
            talker: "group-b@chatroom",
            isGroup: true,
            snippet: "3XX 找 SK 16G 2R4 2400",
            time: 120,
            sequence: 4,
            sender: "wxid_seller"
        )

        let result = MessagePresentation.deduplicatedBySenderAndContent(
            MessagePresentation.newestFirst([older, newer, otherSender, differentText])
        )
        XCTAssertEqual(result.count, 3)
        XCTAssertTrue(result.contains(where: { $0.id == newer.id }))
        XCTAssertFalse(result.contains(where: { $0.id == older.id }))
        XCTAssertTrue(result.contains(where: { $0.id == otherSender.id }))
        XCTAssertTrue(result.contains(where: { $0.id == differentText.id }))
    }

    func testCleanDisplayNameRemovesWeChatIdentifiers() {
        XCTAssertEqual(
            MessagePresentation.cleanDisplayName("内存条买卖 4群（43426859077@chatroom）"),
            "内存条买卖 4群"
        )
        XCTAssertEqual(
            MessagePresentation.cleanDisplayName("A007「脚踏轮」（wxid_abc123）"),
            "A007「脚踏轮」"
        )
        XCTAssertEqual(
            MessagePresentation.cleanDisplayName("文 (wxid_friend)"),
            "文"
        )
        XCTAssertEqual(
            MessagePresentation.cleanDisplayName("正常名称（四群）"),
            "正常名称（四群）"
        )
        XCTAssertEqual(
            MessagePresentation.cleanDisplayName("wxid_only"),
            "wxid_only"
        )
    }

    @MainActor
    func testSelectingMessageTextCopiesSelectedTextAutomatically() async {
        let coordinator = MessageTextSelectionCoordinator()
        var copied: String?
        coordinator.copyHandler = { copied = $0 }

        let textView = NSTextView()
        textView.string = "实单收5090风扇"
        textView.setSelectedRange(NSRange(location: 3, length: 4))
        coordinator.textViewDidChangeSelection(
            Notification(name: Notification.Name("SelectionTest"), object: textView)
        )

        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(copied, "5090")
    }

    func testMessageHighlightFindsAllCaseInsensitiveRanges() {
        let text = "🧪 ddr5，匹配 DDR5 和 dDr5"
        let ranges = MessagePresentation.matchRanges(in: text, query: " DDR5 ")
        XCTAssertEqual(ranges.map { String(text[$0]) }, ["ddr5", "DDR5", "dDr5"])
        XCTAssertTrue(MessagePresentation.matchRanges(in: text, query: "   ").isEmpty)
        XCTAssertTrue(MessagePresentation.matchRanges(in: text, query: "DDR4").isEmpty)

        let combined = "MT 16G 2666 REG 深圳"
        let combinedRanges = MessagePresentation.matchRanges(in: combined, query: "16G,深圳")
        XCTAssertEqual(combinedRanges.map { String(combined[$0]) }, ["16G", "深圳"])
    }

    func testSearchQueryItemsIncludeCustomConditions() {
        let criteria = SearchCriteria(
            sender: "Alice",
            direction: .incoming,
            timeRange: .week,
            order: .newest
        )
        let now: Int64 = 1_800_000_000
        let items = APIClient.searchQueryItems(
            query: "报价",
            since: criteria.timeRange.since(now: now),
            until: now,
            chatType: ChatScope.group.searchValue,
            inChat: "team@chatroom",
            fromSender: criteria.trimmedSender,
            fromMe: criteria.direction.fromMe,
            order: criteria.order.apiValue
        )
        let values = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value) })
        XCTAssertEqual(values["q"], "报价")
        XCTAssertEqual(values["chat_type"], "group")
        XCTAssertEqual(values["in"], "team@chatroom")
        XCTAssertEqual(values["from"], "Alice")
        XCTAssertEqual(values["from_me"], "0")
        XCTAssertEqual(values["since"], String(now - 7 * 86_400))
        XCTAssertEqual(values["until"], String(now))
        XCTAssertEqual(values["order"], "desc")
    }

    func testOutgoingSearchIgnoresSenderAndSetsFromMe() {
        let items = APIClient.searchQueryItems(
            query: "合同",
            fromSender: "Alice",
            fromMe: true
        )
        let names = Set(items.map(\.name))
        XCTAssertTrue(names.contains("from_me"))
        XCTAssertFalse(names.contains("from"))
        XCTAssertEqual(items.first(where: { $0.name == "from_me" })?.value, "1")
    }

    func testSearchCriteriaDefaultCountAndTimeBounds() {
        let criteria = SearchCriteria()
        XCTAssertEqual(criteria.activeConditionCount, 0)
        XCTAssertEqual(criteria.timeRange, .day)
        XCTAssertEqual(
            criteria.since(now: 1_800_000_000),
            1_800_000_000 - 86_400
        )
        XCTAssertNil(SearchTimeRange.any.since(now: 1_800_000_000))
        XCTAssertEqual(
            SearchTimeRange.month.since(now: 1_800_000_000),
            1_800_000_000 - 30 * 86_400
        )
    }

    func testRecent24HoursRollsBackFromCurrentTimeAcrossMidnight() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let now = try XCTUnwrap(
            calendar.date(
                from: DateComponents(
                    year: 2026,
                    month: 12,
                    day: 18,
                    hour: 0,
                    minute: 2
                )
            )
        )
        let expected = try XCTUnwrap(
            calendar.date(
                from: DateComponents(
                    year: 2026,
                    month: 12,
                    day: 17,
                    hour: 0,
                    minute: 2
                )
            )
        )
        let nowSeconds = Int64(now.timeIntervalSince1970)
        XCTAssertEqual(
            SearchTimeRange.day.since(now: nowSeconds),
            Int64(expected.timeIntervalSince1970)
        )
        XCTAssertEqual(
            TimelineSyncPolicy.initialSince(now: nowSeconds),
            Int64(expected.timeIntervalSince1970)
        )
    }

    func testCustomSearchTimeRangeParsesChineseAndEnglishDurations() {
        let now: Int64 = 1_800_000_000
        XCTAssertEqual(
            SearchTimeRange.custom.since(now: now, customText: "一天"),
            now - 86_400
        )
        XCTAssertEqual(
            SearchTimeRange.custom.since(now: now, customText: "两天"),
            now - 2 * 86_400
        )
        XCTAssertEqual(
            SearchTimeRange.custom.since(now: now, customText: "一个小时"),
            now - 3_600
        )
        XCTAssertEqual(
            SearchTimeRange.custom.since(now: now, customText: "两个小时"),
            now - 2 * 3_600
        )
        XCTAssertEqual(
            SearchTimeRange.custom.since(now: now, customText: "1天2小时"),
            now - 86_400 - 7_200
        )
        XCTAssertEqual(
            SearchTimeRange.custom.since(now: now, customText: "1.5小时"),
            now - 5_400
        )
        XCTAssertEqual(
            SearchTimeRange.custom.since(now: now, customText: "2h"),
            now - 7_200
        )
        XCTAssertEqual(
            SearchTimeRange.custom.since(now: now, customText: "半小时"),
            now - 1_800
        )
        XCTAssertNil(SearchTimeRange.custom.since(now: now, customText: "abc"))
        XCTAssertNil(SearchTimeRange.custom.since(now: now, customText: "0天"))

        var criteria = SearchCriteria()
        criteria.timeRange = .custom
        criteria.customDuration = "两个小时"
        XCTAssertEqual(criteria.since(now: now), now - 7_200)
        XCTAssertEqual(criteria.activeConditionCount, 1)
        XCTAssertFalse(criteria.hasInvalidCustomDuration)

        criteria.customDuration = "invalid"
        XCTAssertTrue(criteria.hasInvalidCustomDuration)
        XCTAssertNil(criteria.since(now: now))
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
        snippet: String = "你好",
        time: Int64 = 1_800_000_000,
        sequence: Int64 = 10,
        sender: String? = nil,
        msgType: UInt32 = 1
    ) -> TimelineMessage {
        TimelineMessage(
            sortSeq: sequence,
            serverID: 20,
            msgType: msgType,
            subType: 0,
            sender: sender ?? talker,
            senderDisplayName: isGroup ? "群友" : "好友",
            talker: talker,
            talkerDisplayName: isGroup ? "群聊" : "好友",
            createTime: time,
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
