import Combine
import Foundation

enum MessagePaneRole: String, CaseIterable {
    case buyer
    case seller

    var title: String { self == .buyer ? "买方信息" : "卖方信息" }
}

/// Only the account's live feed is shared. Each view owns its own presentation and remote search.
@MainActor
final class MessagePaneModel: ObservableObject {
    let role: MessagePaneRole
    private let runtime: AccountRuntime
    private var runtimeObservation: AnyCancellable?
    private var searchRequestID = UUID()
    private var remoteSearchResults: [TimelineMessage] = []
    @Published private(set) var completedSearchQuery: String?
    @Published private(set) var searchText = ""
    @Published var selectedMessage: TimelineMessage?
    @Published var showInspector = false
    @Published var errorMessage: String?

    @Published var filter: MessageFilter {
        didSet {
            guard filter != oldValue else { return }
            if filter.keywordFilter != oldValue.keywordFilter {
                runtime.saveKeywordFilter(filter.keywordFilter, for: role)
            }
            invalidateRemoteSearch()
        }
    }

    @Published var searchCriteria = SearchCriteria() {
        didSet {
            if searchCriteria != oldValue { invalidateRemoteSearch() }
        }
    }

    init(runtime: AccountRuntime, role: MessagePaneRole) {
        self.runtime = runtime
        self.role = role
        self.filter = MessageFilter(keywordFilter: runtime.keywordFilter(for: role))
        runtimeObservation = runtime.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    var talkers: [(id: String, name: String)] { runtime.talkers }
    var isRemoteSearchActive: Bool { completedSearchQuery != nil }
    var displayedSearchQuery: String {
        completedSearchQuery ?? searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var activeMessageKeywordCount: Int { filter.keywordFilter.activeCount }
    var activeSearchConditionCount: Int {
        searchCriteria.activeConditionCount + (filter.scope != .all ? 1 : 0)
            + (filter.type != .all ? 1 : 0) + (filter.talker != nil ? 1 : 0)
    }
    var matchedMessageCount: Int {
        guard filter.keywordFilter.isActive else { return 0 }
        return orderedUnique(runtime.messages.filter { filter.keywordFilter.matches(message: $0) }).count
    }
    var displayedMessages: [TimelineMessage] {
        var displayFilter = filter
        let source = isRemoteSearchActive ? remoteSearchResults : runtime.messages
        if isRemoteSearchActive { displayFilter.localQuery = "" }
        return orderedUnique(displayFilter.apply(to: source))
    }

    func updateSearchText(_ text: String) {
        guard text != searchText else { return }
        searchText = text
        filter.localQuery = text
    }

    func submitSearch() async {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            clearSearch()
            return
        }
        guard !searchCriteria.hasInvalidCustomDuration else {
            errorMessage = "无法识别自定义时间范围，请输入如“2小时”或“2天”。"
            return
        }
        let requestID = UUID()
        searchRequestID = requestID
        do {
            let results = try await runtime.search(query: query, filter: filter, criteria: searchCriteria)
            guard !Task.isCancelled, searchRequestID == requestID else { return }
            remoteSearchResults = results
            completedSearchQuery = query
            selectedMessage = nil
            showInspector = false
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, searchRequestID == requestID else { return }
            errorMessage = (error as? APIClientError)?.errorDescription ?? "本机服务请求失败。"
        }
    }

    func clearSearch() {
        updateSearchText("")
        filter.localQuery = ""
        searchRequestID = UUID()
        clearSearchResults()
    }

    func resetFilters() {
        filter = MessageFilter()
        searchCriteria = SearchCriteria()
        clearSearch()
    }

    func resetSearchCriteria() {
        filter.scope = .all
        filter.type = .all
        filter.talker = nil
        searchCriteria = SearchCriteria()
    }

    func select(_ message: TimelineMessage) {
        guard let visible = displayedMessages.first(where: { $0.id == message.id }) else { return }
        selectedMessage = visible
        showInspector = true
    }

    private func invalidateRemoteSearch() {
        searchRequestID = UUID()
        if isRemoteSearchActive { clearSearchResults() }
    }

    private func clearSearchResults() {
        remoteSearchResults = []
        completedSearchQuery = nil
        selectedMessage = nil
        showInspector = false
    }

    private func orderedUnique(_ messages: [TimelineMessage]) -> [TimelineMessage] {
        MessagePresentation.deduplicatedBySenderAndContent(MessagePresentation.newestFirst(messages))
    }
}
