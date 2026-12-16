import Foundation

struct CursorState: Codable, Sendable {
    var account: String
    var lastMessageTime: Int64
    var lastReconciledTime: Int64
    var seenIDs: [String]

    static let empty = CursorState(
        account: "",
        lastMessageTime: 0,
        lastReconciledTime: 0,
        seenIDs: []
    )
}

actor MessageStore {
    private let defaults: UserDefaults
    private var cursor = CursorState.empty
    private var seen = Set<String>()
    private var messagesByID: [String: TimelineMessage] = [:]

    init(suiteName: String? = nil) {
        if let suiteName, let defaults = UserDefaults(suiteName: suiteName) {
            self.defaults = defaults
        } else {
            self.defaults = .standard
        }
    }

    func configure(account: String) {
        guard cursor.account != account else {
            return
        }
        cursor = Self.load(account: account, defaults: defaults)
        seen = Set(cursor.seenIDs)
        messagesByID.removeAll(keepingCapacity: true)
    }

    func cursorSnapshot() -> CursorState {
        cursor
    }

    @discardableResult
    func merge(_ messages: [TimelineMessage], forAccount account: String? = nil) -> [TimelineMessage] {
        guard account == nil || cursor.account == account else { return [] }
        var fresh: [TimelineMessage] = []
        for message in messages {
            guard !seen.contains(message.id) else {
                continue
            }
            seen.insert(message.id)
            messagesByID[message.id] = message
            cursor.lastMessageTime = max(cursor.lastMessageTime, message.createTime)
            fresh.append(message)
        }
        messagesByID = Dictionary(
            uniqueKeysWithValues: messagesByID.values
                .sorted { lhs, rhs in
                    if lhs.createTime == rhs.createTime {
                        return lhs.sortSeq < rhs.sortSeq
                    }
                    return lhs.createTime < rhs.createTime
                }
                .suffix(5_000)
                .map { ($0.id, $0) }
        )
        trimSeen()
        persist()
        return fresh.sorted(by: Self.order)
    }

    func markReconciled(_ timestamp: Int64, forAccount account: String? = nil) {
        guard account == nil || cursor.account == account else { return }
        cursor.lastReconciledTime = max(cursor.lastReconciledTime, timestamp)
        persist()
    }

    func allMessages() -> [TimelineMessage] {
        messagesByID.values.sorted(by: Self.order)
    }

    func clear() {
        let account = cursor.account
        if !account.isEmpty {
            defaults.removeObject(forKey: "cursor.\(account)")
        }
        cursor = .empty
        cursor.account = account
        seen.removeAll()
        messagesByID.removeAll()
    }

    private func trimSeen() {
        guard seen.count > 5_000 else {
            cursor.seenIDs = Array(seen)
            return
        }
        let recent = messagesByID.values
            .sorted(by: Self.order)
            .suffix(5_000)
            .map(\.id)
        seen = Set(recent)
        cursor.seenIDs = recent
    }

    private func persist() {
        cursor.seenIDs = Array(seen)
        guard !cursor.account.isEmpty else {
            return
        }
        guard let data = try? JSONEncoder().encode(cursor) else {
            return
        }
        defaults.set(data, forKey: "cursor.\(cursor.account)")
    }

    private static func load(account: String, defaults: UserDefaults) -> CursorState {
        guard
            let data = defaults.data(forKey: "cursor.\(account)"),
            let state = try? JSONDecoder().decode(CursorState.self, from: data),
            state.account == account
        else {
            return CursorState(
                account: account,
                lastMessageTime: 0,
                lastReconciledTime: 0,
                seenIDs: []
            )
        }
        return state
    }

    private static func order(_ lhs: TimelineMessage, _ rhs: TimelineMessage) -> Bool {
        if lhs.createTime == rhs.createTime {
            return lhs.sortSeq < rhs.sortSeq
        }
        return lhs.createTime < rhs.createTime
    }
}
