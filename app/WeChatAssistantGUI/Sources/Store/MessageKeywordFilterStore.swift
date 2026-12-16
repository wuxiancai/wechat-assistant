import Foundation

enum MessageKeywordFilterStore {
    private static let key = "wechatAssistant.messageKeywordFilter.v1"

    static func load(defaults: UserDefaults = .standard) -> MessageKeywordFilter {
        guard
            let data = defaults.data(forKey: key),
            let filter = try? JSONDecoder().decode(MessageKeywordFilter.self, from: data)
        else {
            return MessageKeywordFilter()
        }
        return filter
    }

    static func save(
        _ filter: MessageKeywordFilter,
        defaults: UserDefaults = .standard
    ) {
        guard let data = try? JSONEncoder().encode(filter) else { return }
        defaults.set(data, forKey: key)
    }
}
