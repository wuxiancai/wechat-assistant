import Foundation
import CryptoKit

enum Direction: String, Codable, Sendable {
    case incoming
    case outgoing
    case unknown

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self = Direction(rawValue: value) ?? .unknown
    }
}

struct AccountInfo: Codable, Hashable, Sendable {
    let wxid: String
    let name: String
}

struct HealthResponse: Codable, Sendable {
    let ready: Bool
    let currentAccount: AccountInfo?
    let capabilities: [String]?

    enum CodingKeys: String, CodingKey {
        case ready
        case currentAccount = "current_account"
        case capabilities
    }
}

struct BackendAccountStatus: Codable, Hashable, Identifiable, Sendable {
    let accountID: String
    let baseWxid: String
    let displayName: String?
    let hasKey: Bool
    let hasDataKey: Bool
    let encKeyCount: Int
    let lastActivity: Int64?
    let isActive: Bool

    var id: String { accountID }

    var accountInfo: AccountInfo {
        AccountInfo(
            wxid: baseWxid.isEmpty ? accountID : baseWxid,
            name: displayName ?? accountID
        )
    }

    enum CodingKeys: String, CodingKey {
        case accountID = "account_id"
        case baseWxid = "base_wxid"
        case displayName = "display_name"
        case hasKey = "has_key"
        case hasDataKey = "has_data_key"
        case encKeyCount = "enc_key_count"
        case lastActivity = "last_activity"
        case isActive = "is_active"
    }
}

struct BackendStatusResponse: Codable, Sendable {
    let wechatRunning: Bool
    let wechatPIDs: [Int]
    let wechatVersion: String?
    let accounts: [BackendAccountStatus]

    var processCount: Int { wechatPIDs.count }
    var activeAccountCount: Int { accounts.filter(\.isActive).count }

    enum CodingKeys: String, CodingKey {
        case wechatRunning = "wechat_running"
        case wechatPIDs = "wechat_pids"
        case wechatVersion = "wechat_version"
        case accounts
    }
}

struct BackendDiscoveryResult: Sendable {
    let status: BackendStatusResponse
    let keyScanError: String?
}

struct ManagedAccountService: Identifiable, Sendable {
    let account: BackendAccountStatus
    let baseURL: URL
    let runtimeRoot: URL?

    var id: String { account.id }
    var accountInfo: AccountInfo { account.accountInfo }
}

struct Paging: Codable, Hashable, Sendable {
    let limit: Int
    let offset: Int
    let returned: Int
    let hasMore: Bool
    let total: Int

    enum CodingKeys: String, CodingKey {
        case limit
        case offset
        case returned
        case hasMore = "has_more"
        case total
    }
}

struct Stats: Codable, Sendable {
    let scanned: Int?
    let skipped: Int?
    let elapsedMs: Int?

    enum CodingKeys: String, CodingKey {
        case scanned
        case skipped
        case elapsedMs = "elapsed_ms"
    }
}

struct TimelineEnvelope: Codable, Sendable {
    let items: [TimelineMessage]
    let paging: Paging
    let stats: Stats?
}

struct TimelineMessage: Codable, Hashable, Identifiable, Sendable {
    let sortSeq: Int64
    let serverID: Int64
    let msgType: UInt32
    let subType: UInt32
    let sender: String
    let senderDisplayName: String
    let talker: String
    let talkerDisplayName: String
    let createTime: Int64
    let status: Int32
    let direction: Direction
    let snippet: String

    var id: String { MessageIdentity.make(from: self) }
    var isGroup: Bool { talker.hasSuffix("@chatroom") }
    var searchableText: String {
        "\(snippet) \(senderDisplayName) \(talkerDisplayName)"
    }

    enum CodingKeys: String, CodingKey {
        case sortSeq = "sort_seq"
        case serverID = "server_id"
        case msgType = "msg_type"
        case subType = "sub_type"
        case sender
        case senderDisplayName = "sender_display_name"
        case talker
        case talkerDisplayName = "talker_display_name"
        case createTime = "create_time"
        case status
        case direction
        case snippet
    }
}

struct SearchEnvelope: Codable, Sendable {
    let items: [SearchHit]
    let paging: Paging
    let stats: Stats?
}

struct SearchHit: Codable, Hashable, Identifiable, Sendable {
    let serverID: Int64
    let talker: String
    let talkerDisplayName: String
    let sender: String
    let senderDisplayName: String
    let direction: Direction
    let createTime: Int64
    let sortSeq: Int64
    let msgType: UInt32
    let subType: UInt32
    let snippet: String
    let hitType: String

    var id: String { "search:\(talker):\(talker):\(serverID):\(sortSeq):\(createTime)" }

    enum CodingKeys: String, CodingKey {
        case serverID = "server_id"
        case talker
        case talkerDisplayName = "talker_display_name"
        case sender
        case senderDisplayName = "sender_display_name"
        case direction
        case createTime = "create_time"
        case sortSeq = "sort_seq"
        case msgType = "msg_type"
        case subType = "sub_type"
        case snippet
        case hitType = "hit_type"
    }

    var timelineMessage: TimelineMessage {
        TimelineMessage(
            sortSeq: sortSeq,
            serverID: serverID,
            msgType: msgType,
            subType: subType,
            sender: sender,
            senderDisplayName: senderDisplayName,
            talker: talker,
            talkerDisplayName: talkerDisplayName,
            createTime: createTime,
            status: 0,
            direction: direction,
            snippet: snippet
        )
    }
}

struct ServerStatusReport: Codable, Sendable {
    let status: String
    let ready: Bool
    let baseURL: String?
    let cliVersion: String?
    let currentAccount: AccountInfo?

    enum CodingKeys: String, CodingKey {
        case status
        case ready
        case baseURL = "base_url"
        case cliVersion = "cli_version"
        case currentAccount = "current_account"
    }
}

struct BackendMetadata: Codable, Sendable {
    let name: String
    let version: String
    let commit: String
    let builtAt: String
    let source: String
    let binarySHA256: String
    let serverURL: String

    enum CodingKeys: String, CodingKey {
        case name
        case version
        case commit
        case builtAt = "built_at"
        case source
        case binarySHA256 = "binary_sha256"
        case serverURL = "server_url"
    }
}

enum MessageIdentity {
    static func make(from message: TimelineMessage) -> String {
        let material = [
            message.talker,
            String(message.serverID),
            String(message.sortSeq),
            String(message.createTime),
            String(message.msgType),
            String(message.subType),
            message.sender,
            message.snippet,
        ].joined(separator: "\u{1f}")
        return SHA256.hash(data: Data(material.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}

enum ChatScope: String, CaseIterable, Identifiable {
    case all
    case privateChat = "private"
    case group

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "全部"
        case .privateChat: "私聊"
        case .group: "群聊"
        }
    }

    var searchValue: String? {
        self == .all ? nil : rawValue
    }
}

enum MessageTypeFilter: String, CaseIterable, Identifiable {
    case all
    case text
    case image
    case voice
    case video
    case file
    case link
    case system
    case revoke

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "全部类型"
        case .text: "文本"
        case .image: "图片"
        case .voice: "语音"
        case .video: "视频"
        case .file: "文件"
        case .link: "链接"
        case .system: "系统"
        case .revoke: "撤回"
        }
    }

    func matches(_ message: TimelineMessage) -> Bool {
        switch self {
        case .all:
            return true
        case .text:
            return message.msgType == 1
        case .image:
            return message.msgType == 3
        case .voice:
            return message.msgType == 34
        case .video:
            return message.msgType == 43
        case .file:
            return message.snippet.hasPrefix("[文件]")
        case .link:
            return message.snippet.hasPrefix("[链接]")
        case .system:
            return message.msgType == 10_000
        case .revoke:
            return message.msgType == 10_002 || message.snippet.hasPrefix("[revoke]")
        }
    }
}

enum SearchDirection: String, CaseIterable, Identifiable, Sendable {
    case all
    case incoming
    case outgoing

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "全部方向"
        case .incoming: "对方发送"
        case .outgoing: "我发送"
        }
    }

    var fromMe: Bool? {
        switch self {
        case .all: nil
        case .incoming: false
        case .outgoing: true
        }
    }
}

enum DurationInputParser {
    private static let pattern = #"(?i)(\d+(?:\.\d+)?|[零〇一二两三四五六七八九十百半]+)\s*个?\s*(秒钟|秒|分钟|小时|钟头|时|天|日|周|星期|礼拜|个月|月|年|seconds?|secs?|s|minutes?|mins?|months?|mo|m|hours?|hrs?|h|days?|d|weeks?|w|years?|y)(?![a-z])"#
    private static let regex = try! NSRegularExpression(pattern: pattern)

    static func seconds(from text: String) -> Int64? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        let matches = regex.matches(in: trimmed, range: range)
        guard !matches.isEmpty else { return nil }

        var total = 0.0
        let leftover = NSMutableString(string: trimmed)
        for match in matches.reversed() {
            guard let numberRange = Range(match.range(at: 1), in: trimmed),
                  let unitRange = Range(match.range(at: 2), in: trimmed),
                  let number = parseNumber(String(trimmed[numberRange])),
                  let multiplier = multiplier(for: String(trimmed[unitRange]).lowercased()) else {
                return nil
            }
            total += number * multiplier
            leftover.replaceCharacters(in: match.range, with: " ")
        }

        let remaining = (leftover as String).filter {
            !$0.isWhitespace && !",，+、和及".contains($0)
        }
        guard remaining.isEmpty,
              total.isFinite,
              total > 0,
              total <= 100 * 365 * 86_400 else {
            return nil
        }
        let value = Int64(total.rounded())
        return value > 0 ? value : nil
    }

    private static func parseNumber(_ token: String) -> Double? {
        if let value = Double(token) {
            return value
        }
        if token == "半" {
            return 0.5
        }
        let digits: [Character: Int] = [
            "零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "三": 3,
            "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9,
        ]
        var total = 0
        var current = 0
        var sawDigit = false
        for character in token {
            if let digit = digits[character] {
                current = digit
                sawDigit = true
            } else if character == "十" {
                total += max(current, 1) * 10
                current = 0
                sawDigit = true
            } else if character == "百" {
                total += max(current, 1) * 100
                current = 0
                sawDigit = true
            } else {
                return nil
            }
        }
        guard sawDigit else { return nil }
        return Double(total + current)
    }

    private static func multiplier(for unit: String) -> Double? {
        switch unit {
        case "秒钟", "秒", "second", "seconds", "sec", "secs", "s":
            1
        case "分钟", "分", "minute", "minutes", "min", "mins", "m":
            60
        case "小时", "钟头", "时", "hour", "hours", "hr", "hrs", "h":
            3_600
        case "天", "日", "day", "days", "d":
            86_400
        case "周", "星期", "礼拜", "week", "weeks", "w":
            604_800
        case "个月", "月", "month", "months", "mo":
            2_592_000
        case "年", "year", "years", "y":
            31_536_000
        default:
            nil
        }
    }
}

enum SearchTimeRange: String, CaseIterable, Identifiable, Sendable {
    case any
    case day
    case week
    case month
    case quarter
    case year
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .any: "不限时间"
        case .day: "最近 24 小时"
        case .week: "最近 7 天"
        case .month: "最近 30 天"
        case .quarter: "最近 90 天"
        case .year: "最近 1 年"
        case .custom: "自定义"
        }
    }

    func since(now: Int64, customText: String = "") -> Int64? {
        let seconds: Int64
        switch self {
        case .any:
            return nil
        case .day:
            seconds = 86_400
        case .week:
            seconds = 7 * 86_400
        case .month:
            seconds = 30 * 86_400
        case .quarter:
            seconds = 90 * 86_400
        case .year:
            seconds = 365 * 86_400
        case .custom:
            guard let custom = DurationInputParser.seconds(from: customText) else {
                return nil
            }
            seconds = custom
        }
        return max(0, now - seconds)
    }
}

enum SearchSortOrder: String, CaseIterable, Identifiable, Sendable {
    case newest
    case oldest

    var id: String { rawValue }

    var title: String {
        switch self {
        case .newest: "最新优先"
        case .oldest: "最早优先"
        }
    }

    var apiValue: String {
        switch self {
        case .newest: "desc"
        case .oldest: "asc"
        }
    }
}

struct SearchCriteria: Equatable, Sendable {
    var sender: String = ""
    var direction: SearchDirection = .all
    var timeRange: SearchTimeRange = .day
    var order: SearchSortOrder = .newest
    var customDuration: String = ""

    var trimmedSender: String {
        sender.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var hasInvalidCustomDuration: Bool {
        timeRange == .custom
            && DurationInputParser.seconds(from: customDuration) == nil
    }

    func since(now: Int64) -> Int64? {
        timeRange.since(now: now, customText: customDuration)
    }

    var activeConditionCount: Int {
        var count = 0
        if !trimmedSender.isEmpty { count += 1 }
        if direction != .all { count += 1 }
        if timeRange != .day { count += 1 }
        if order != .newest { count += 1 }
        return count
    }
}

enum KeywordMatchMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case any
    case all

    var id: String { rawValue }

    var title: String {
        switch self {
        case .any: "任一条件 OR"
        case .all: "全部条件 AND"
        }
    }
}

struct MessageKeywordFilter: Codable, Equatable, Hashable, Sendable {
    var mode: KeywordMatchMode = .any
    var conditions: [String] = Array(repeating: "", count: 4)
    var groupOnly: Bool = true

    init(
        mode: KeywordMatchMode = .any,
        conditions: [String] = Array(repeating: "", count: 4),
        groupOnly: Bool = true
    ) {
        self.mode = mode
        self.conditions = conditions
        self.groupOnly = groupOnly
    }

    enum CodingKeys: String, CodingKey {
        case mode
        case conditions
        case groupOnly
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        mode = try container.decodeIfPresent(KeywordMatchMode.self, forKey: .mode) ?? .any
        conditions = try container.decodeIfPresent([String].self, forKey: .conditions)
            ?? Array(repeating: "", count: 4)
        groupOnly = try container.decodeIfPresent(Bool.self, forKey: .groupOnly) ?? true
    }

    var isActive: Bool {
        activeCount > 0
    }

    var activeCount: Int {
        conditions.filter {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }.count
    }

    func matches(_ text: String) -> Bool {
        let normalizedText = SearchQuery.normalizedWhitespace(text)
        let conditionMatches = conditions.compactMap { condition -> Bool? in
            let words = condition
                .components(separatedBy: .whitespacesAndNewlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard !words.isEmpty else { return nil }
            return words.allSatisfy { word in
                let alternatives = word
                    .components(separatedBy: CharacterSet(charactersIn: "/|,，;；"))
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                return alternatives.contains {
                    normalizedText.localizedCaseInsensitiveContains($0)
                }
            }
        }
        guard !conditionMatches.isEmpty else { return true }
        switch mode {
        case .any:
            return conditionMatches.contains(true)
        case .all:
            return conditionMatches.allSatisfy { $0 }
        }
    }

    func matches(message: TimelineMessage) -> Bool {
        if isActive && groupOnly && !message.isGroup {
            return false
        }
        return matches(message.snippet)
    }
}

struct MessageFilter: Equatable, Sendable {
    var scope: ChatScope = .all
    var type: MessageTypeFilter = .all
    var talker: String?
    var localQuery: String = ""
    var keywordFilter = MessageKeywordFilter()

    func apply(to messages: [TimelineMessage]) -> [TimelineMessage] {
        let needle = localQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return messages.filter { message in
            switch scope {
            case .all:
                break
            case .privateChat where message.isGroup:
                return false
            case .group where !message.isGroup:
                return false
            default:
                break
            }
            if let talker, message.talker != talker {
                return false
            }
            guard type.matches(message) else {
                return false
            }
            guard keywordFilter.matches(message: message) else {
                return false
            }
            if !needle.isEmpty {
                if !SearchQuery.matches(message.snippet, query: needle) {
                    return false
                }
            }
            return true
        }
    }
}

enum SearchQuery {
    static func conditions(from query: String) -> [String] {
        query
            .split(whereSeparator: { $0 == "," || $0 == "，" })
            .map { normalizedWhitespace(String($0)) }
            .filter { !$0.isEmpty }
    }

    static func normalizedWhitespace(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func matches(_ text: String, query: String) -> Bool {
        let conditions = conditions(from: query)
        guard !conditions.isEmpty else { return true }
        let haystack = normalizedWhitespace(text)
        return conditions.allSatisfy {
            haystack.localizedCaseInsensitiveContains($0)
        }
    }
}

enum MessagePresentation {
    static func newestFirst(_ messages: [TimelineMessage]) -> [TimelineMessage] {
        messages.sorted { lhs, rhs in
            if lhs.createTime != rhs.createTime { return lhs.createTime > rhs.createTime }
            if lhs.sortSeq != rhs.sortSeq { return lhs.sortSeq > rhs.sortSeq }
            return lhs.id > rhs.id
        }
    }

    static func deduplicatedBySenderAndContent(
        _ messages: [TimelineMessage]
    ) -> [TimelineMessage] {
        var seen = Set<String>()
        return messages.filter { message in
            guard message.msgType == 1 else { return true }
            let normalized = SearchQuery.normalizedWhitespace(message.snippet).lowercased()
            guard !normalized.isEmpty else { return true }
            let sender = message.sender.isEmpty ? message.talker : message.sender
            return seen.insert("\(sender)\u{1f}\(normalized)").inserted
        }
    }

    static func cleanDisplayName(_ displayName: String) -> String {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let opening: Character
        let closing: Character
        if trimmed.hasSuffix("）") {
            opening = "（"
            closing = "）"
        } else if trimmed.hasSuffix(")") {
            opening = "("
            closing = ")"
        } else {
            return trimmed
        }
        guard trimmed.last == closing,
              let openIndex = trimmed.lastIndex(of: opening) else {
            return trimmed
        }
        let idStart = trimmed.index(after: openIndex)
        let idEnd = trimmed.index(before: trimmed.endIndex)
        let id = String(trimmed[idStart..<idEnd])
        let looksLikeID = id.hasPrefix("wxid_")
            || id.hasSuffix("@chatroom")
            || (
                id.count >= 6
                    && id.allSatisfy {
                        $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-")
                    }
                    && id.contains(where: \.isNumber)
            )
        guard looksLikeID else { return trimmed }
        return String(trimmed[..<openIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func matchRanges(in text: String, query: String) -> [Range<String.Index>] {
        let conditions = SearchQuery.conditions(from: query)
        guard !conditions.isEmpty else { return [] }
        var ranges: [Range<String.Index>] = []
        for condition in conditions {
            let direct = allRanges(of: condition, in: text)
            if !direct.isEmpty {
                ranges.append(contentsOf: direct)
                continue
            }
            for term in condition.split(whereSeparator: \.isWhitespace) {
                ranges.append(contentsOf: allRanges(of: String(term), in: text))
            }
        }
        var unique: [Range<String.Index>] = []
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound })
        where !unique.contains(range) {
            unique.append(range)
        }
        return unique
    }

    private static func allRanges(
        of query: String,
        in text: String
    ) -> [Range<String.Index>] {
        guard !query.isEmpty else { return [] }
        var ranges: [Range<String.Index>] = []
        var next = text.startIndex
        while next < text.endIndex,
              let match = text.range(
                of: query,
                options: .caseInsensitive,
                range: next..<text.endIndex,
                locale: .current
              ),
              !match.isEmpty {
            ranges.append(match)
            next = match.upperBound
        }
        return ranges
    }
}

enum ConnectionState: Equatable, Sendable {
    case checking
    case connecting
    case connected
    case reconnecting(seconds: Int)
    case notReady
    case unavailable(String)

    var title: String {
        switch self {
        case .checking: "检查中"
        case .connecting: "等待实时连接确认"
        case .connected: "实时连接已确认"
        case .reconnecting(let seconds): "\(seconds) 秒后重连"
        case .notReady: "未就绪"
        case .unavailable: "服务不可用"
        }
    }
}

enum SetupCheckState: String, Codable, Sendable {
    case satisfied
    case userActionRequired
    case failed
}

enum SetupCheckID: String, CaseIterable, Identifiable, Sendable {
    case backend
    case sip
    case developerTools
    case developerGroup
    case lldb
    case python
    case wechatProcess
    case wechatLogin
    case service
    case health
    case timeline

    var id: String { rawValue }

    var title: String {
        switch self {
        case .backend: "内置后端"
        case .sip: "SIP"
        case .developerTools: "Developer Tools"
        case .developerGroup: "_developer 组"
        case .lldb: "LLDB"
        case .python: "Python 3"
        case .wechatProcess: "微信运行"
        case .wechatLogin: "微信登录"
        case .service: "本机 HTTP 服务"
        case .health: "后端健康"
        case .timeline: "消息读取"
        }
    }
}

struct SetupCheck: Identifiable, Sendable {
    let id: SetupCheckID
    var state: SetupCheckState
    var summary: String
    var why: String
    var risk: String
    var steps: [String]
    var command: String?
}

extension TimelineMessage {
    var systemImage: String {
        if snippet.hasPrefix("[文件]") { return "doc" }
        if snippet.hasPrefix("[链接]") { return "link" }
        if snippet.hasPrefix("[引用]") { return "quote.bubble" }
        if snippet.hasPrefix("[聊天记录]") {
            return "bubble.left.and.text.bubble.right"
        }
        return switch msgType {
        case 1: "text.bubble"
        case 3: "photo"
        case 34: "waveform"
        case 42: "person.crop.rectangle"
        case 43: "video"
        case 47: "face.smiling"
        case 48: "location"
        case 10_000: "gearshape"
        case 10_002: "arrow.uturn.backward.circle"
        default: "questionmark.bubble"
        }
    }

    var readableType: String {
        if snippet.hasPrefix("[文件]") { return "文件" }
        if snippet.hasPrefix("[链接]") { return "链接" }
        if snippet.hasPrefix("[引用]") { return "引用" }
        return switch msgType {
        case 1: "文本"
        case 3: "图片"
        case 34: "语音"
        case 42: "名片"
        case 43: "视频"
        case 47: "表情"
        case 48: "位置"
        case 49: "应用消息"
        case 10_000: "系统"
        case 10_002: "撤回"
        default: "未知类型 \(msgType)"
        }
    }
}
