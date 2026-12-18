import Foundation

enum MessageKeywordFilterStore {
    private static let key = "wechatAssistant.messageKeywordFilter.v1"

    static func load(defaults: UserDefaults = .standard) -> MessageKeywordFilter {
        decodedFilter(at: key, defaults: defaults) ?? MessageKeywordFilter()
    }

    static func save(
        _ filter: MessageKeywordFilter,
        defaults: UserDefaults = .standard
    ) {
        save(filter, at: key, defaults: defaults)
    }

    static func load(
        accountID: String, role: MessagePaneRole, defaults: UserDefaults
    ) -> MessageKeywordFilter {
        decodedFilter(at: scopedKey(accountID: accountID, role: role), defaults: defaults)
            ?? load(defaults: defaults)
    }

    static func save(
        _ filter: MessageKeywordFilter, accountID: String, role: MessagePaneRole, defaults: UserDefaults
    ) {
        save(filter, at: scopedKey(accountID: accountID, role: role), defaults: defaults)
    }

    private static func scopedKey(accountID: String, role: MessagePaneRole) -> String {
        "\(key).\(role.rawValue).\(accountID)"
    }

    private static func decodedFilter(at key: String, defaults: UserDefaults) -> MessageKeywordFilter? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(MessageKeywordFilter.self, from: data)
    }

    private static func save(_ filter: MessageKeywordFilter, at key: String, defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(filter) else { return }
        defaults.set(data, forKey: key)
    }
}
