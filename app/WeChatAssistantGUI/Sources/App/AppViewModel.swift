import Combine
import Foundation

@MainActor
final class AppViewModel: ObservableObject {
    @Published private(set) var messages: [TimelineMessage] = []
    @Published private(set) var remoteSearchResults: [TimelineMessage] = []
    @Published private(set) var connectionState: ConnectionState = .checking
    @Published private(set) var currentAccount: AccountInfo?
    @Published private(set) var lastSyncDate: Date?
    @Published private(set) var isRefreshing = false
    @Published private(set) var unreadCount = 0
    @Published var filter = MessageFilter() {
        didSet {
            guard filter != oldValue else { return }
            if filter.keywordFilter != oldValue.keywordFilter {
                MessageKeywordFilterStore.save(filter.keywordFilter)
                unreadCount = 0
            }
            invalidateRemoteSearch()
        }
    }
    @Published var searchCriteria = SearchCriteria() {
        didSet {
            guard searchCriteria != oldValue else { return }
            invalidateRemoteSearch()
        }
    }
    @Published var selectedMessage: TimelineMessage?
    @Published var showInspector = false
    @Published var showSetup = false
    @Published var searchText = "" {
        didSet {
            guard searchText != oldValue else { return }
            searchRequestID = UUID()
            if isRemoteSearchActive {
                clearSearchResults()
            }
        }
    }
    @Published private(set) var completedSearchQuery: String?
    @Published var errorMessage: String?

    let setup: SetupCoordinator

    private let backend: BackendManager
    private let apiClient: APIClient
    private let sseClient: SSEClient
    private let store: MessageStore
    private var sseTask: Task<Void, Never>?
    private var started = false
    private var hasLoadedInitialData = false
    private var isCheckingSetup = false
    private var presentationID = UUID()
    private var searchRequestID = UUID()

    private struct PresentationScope {
        let id: UUID
        let accountID: String
    }

    init() {
        filter = MessageFilter(keywordFilter: MessageKeywordFilterStore.load())
        let backend = BackendManager()
        let apiClient = APIClient()
        self.backend = backend
        self.apiClient = apiClient
        self.sseClient = SSEClient()
        self.store = MessageStore()
        self.setup = SetupCoordinator(backend: backend, apiClient: apiClient)
    }

    init(
        backend: BackendManager,
        apiClient: APIClient,
        sseClient: SSEClient,
        store: MessageStore,
        setup: SetupCoordinator
    ) {
        filter = MessageFilter(keywordFilter: MessageKeywordFilterStore.load())
        self.backend = backend
        self.apiClient = apiClient
        self.sseClient = sseClient
        self.store = store
        self.setup = setup
    }

    deinit {
        sseTask?.cancel()
    }

    var isRemoteSearchActive: Bool {
        completedSearchQuery != nil
    }

    var displayedSearchQuery: String {
        completedSearchQuery ?? filter.localQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var activeSearchConditionCount: Int {
        var count = searchCriteria.activeConditionCount
        if filter.scope != .all { count += 1 }
        if filter.type != .all { count += 1 }
        if filter.talker != nil { count += 1 }
        return count
    }

    var activeMessageKeywordCount: Int {
        filter.keywordFilter.activeCount
    }

    var matchedMessageCount: Int {
        guard filter.keywordFilter.isActive else { return 0 }
        return messages.filter { filter.keywordFilter.matches(message: $0) }.count
    }

    var displayedMessages: [TimelineMessage] {
        var displayFilter = filter
        if isRemoteSearchActive {
            // Search results are already matched; the display preview may omit the matching text.
            displayFilter.localQuery = ""
        }
        let source = isRemoteSearchActive ? remoteSearchResults : messages
        return MessagePresentation.newestFirst(displayFilter.apply(to: source))
    }

    var talkers: [(id: String, name: String)] {
        let values = messages.reduce(into: [String: String]()) { result, message in
            result[message.talker] = message.talkerDisplayName
        }
        return values
            .map { (id: $0.key, name: $0.value) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var lastSyncText: String {
        guard let lastSyncDate else {
            return "尚未同步"
        }
        return lastSyncDate.formatted(date: .omitted, time: .standard)
    }

    func start() async {
        guard !started else { return }
        started = true
        await recheckSetup()
    }

    func recheckSetup() async {
        guard !isCheckingSetup else { return }
        isCheckingSetup = true
        defer { isCheckingSetup = false }

        let previousAccountID = currentAccount?.wxid
        presentationID = UUID()
        stop()
        currentAccount = nil
        clearSearch()
        isRefreshing = false
        errorMessage = nil
        connectionState = .checking

        await setup.runChecks()
        guard setup.completed, let account = setup.account, !account.wxid.isEmpty else {
            resetAccountPresentation()
            await store.configure(account: "")
            showSetup = true
            connectionState = .notReady
            return
        }

        if previousAccountID != account.wxid {
            resetAccountPresentation()
        }
        await store.configure(account: account.wxid)
        currentAccount = account
        showSetup = false
        let scope = PresentationScope(id: presentationID, accountID: account.wxid)
        await loadInitialTimeline(in: scope)
        if accepts(scope) {
            startSSE(in: scope)
        }
    }

    func refresh() async {
        guard !isCheckingSetup, setup.completed, let scope = activeScope else {
            showSetup = true
            return
        }
        guard !isRefreshing else { return }
        isRefreshing = true
        defer {
            if presentationID == scope.id { isRefreshing = false }
        }
        await catchUp(showErrors: true, in: scope)
    }

    func submitSearch() async {
        guard !isCheckingSetup, setup.completed, let scope = activeScope else { return }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            clearSearch()
            return
        }
        let requestID = UUID()
        searchRequestID = requestID
        do {
            let now = Int64(Date().timeIntervalSince1970)
            let sender = searchCriteria.trimmedSender
            let response = try await apiClient.search(
                query: query,
                since: searchCriteria.timeRange.since(now: now),
                until: now,
                limit: 100,
                chatType: filter.scope.searchValue,
                inChat: filter.talker,
                fromSender: sender.isEmpty ? nil : sender,
                fromMe: searchCriteria.direction.fromMe,
                order: searchCriteria.order.apiValue
            )
            guard accepts(scope), searchRequestID == requestID else { return }
            remoteSearchResults = response.items.map(\.timelineMessage)
            completedSearchQuery = query
            selectedMessage = nil
            showInspector = false
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            guard accepts(scope), searchRequestID == requestID else { return }
            errorMessage = safeErrorDescription(error)
        }
    }

    func clearSearch() {
        searchRequestID = UUID()
        searchText = ""
        filter.localQuery = ""
        clearSearchResults()
    }

    private func clearSearchResults() {
        remoteSearchResults = []
        completedSearchQuery = nil
        selectedMessage = nil
        showInspector = false
    }

    private func invalidateRemoteSearch() {
        searchRequestID = UUID()
        if isRemoteSearchActive {
            clearSearchResults()
        }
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
        guard
            !isCheckingSetup,
            let scope = activeScope,
            accepts(scope),
            let visibleMessage = displayedMessages.first(where: { $0.id == message.id })
        else { return }
        selectedMessage = visibleMessage
        showInspector = true
    }

    func markRead() {
        unreadCount = 0
    }

    func openSetup() {
        showSetup = true
    }

    func stop() {
        sseTask?.cancel()
        sseTask = nil
    }

    private var activeScope: PresentationScope? {
        currentAccount.map { PresentationScope(id: presentationID, accountID: $0.wxid) }
    }

    private func accepts(_ scope: PresentationScope) -> Bool {
        !Task.isCancelled && presentationID == scope.id && currentAccount?.wxid == scope.accountID
    }

    private func resetAccountPresentation() {
        messages = []
        unreadCount = 0
        lastSyncDate = nil
        hasLoadedInitialData = false
        resetPresentationFilters()
    }

    private func resetPresentationFilters() {
        filter = MessageFilter(keywordFilter: filter.keywordFilter)
        searchCriteria = SearchCriteria()
        clearSearch()
    }

    private func safeErrorDescription(_ error: Error) -> String {
        (error as? APIClientError)?.errorDescription ?? "本机服务请求失败。"
    }

    private func showMessages(_ updates: [TimelineMessage], in scope: PresentationScope) async -> [TimelineMessage] {
        guard accepts(scope) else { return [] }
        let fresh = await store.merge(updates, forAccount: scope.accountID)
        guard accepts(scope), !fresh.isEmpty else { return [] }
        let visible = await store.allMessages()
        guard accepts(scope) else { return [] }
        messages = visible
        return fresh
    }

    private func loadInitialTimeline(in scope: PresentationScope) async {
        let now = Int64(Date().timeIntervalSince1970)
        let since = now - 86_400
        let succeeded = await loadTimeline(since: since, until: now, maximumPages: 10, in: scope)
        guard accepts(scope) else { return }
        hasLoadedInitialData = true
        await store.markReconciled(now, forAccount: scope.accountID)
        guard accepts(scope) else { return }
        if succeeded {
            lastSyncDate = Date()
        }
        connectionState = .connecting
    }

    private func loadTimeline(
        since: Int64,
        until: Int64,
        maximumPages: Int,
        in scope: PresentationScope
    ) async -> Bool {
        var offset = 0
        for _ in 0..<maximumPages {
            guard accepts(scope) else { return false }
            do {
                let page = try await apiClient.timeline(
                    since: since,
                    until: until,
                    limit: 500,
                    offset: offset,
                    order: "asc"
                )
                _ = await showMessages(page.items, in: scope)
                guard accepts(scope) else { return false }
                if !page.paging.hasMore || page.items.isEmpty {
                    break
                }
                offset += page.items.count
            } catch {
                guard accepts(scope) else { return false }
                errorMessage = safeErrorDescription(error)
                return false
            }
        }
        return true
    }

    private func catchUp(showErrors: Bool, in scope: PresentationScope) async {
        guard accepts(scope) else { return }
        let cursor = await store.cursorSnapshot()
        guard accepts(scope) else { return }
        let now = Int64(Date().timeIntervalSince1970)
        let watermark = max(cursor.lastMessageTime, cursor.lastReconciledTime)
        let since = watermark > 0
            ? max(0, watermark - 60)
            : now - 86_400
        var offset = 0
        for _ in 0..<20 {
            guard accepts(scope) else { return }
            do {
                let page = try await apiClient.timeline(
                    since: since,
                    until: now,
                    limit: 500,
                    offset: offset,
                    order: "asc"
                )
                let fresh = await showMessages(page.items, in: scope)
                guard accepts(scope) else { return }
                if hasLoadedInitialData {
                    unreadCount += matchedIncomingCount(in: fresh)
                }
                if !page.paging.hasMore || page.items.isEmpty {
                    break
                }
                offset += page.items.count
            } catch {
                guard accepts(scope) else { return }
                let description = safeErrorDescription(error)
                if showErrors {
                    errorMessage = description
                }
                return
            }
        }
        guard accepts(scope) else { return }
        await store.markReconciled(now, forAccount: scope.accountID)
        guard accepts(scope) else { return }
        lastSyncDate = Date()
        errorMessage = nil
    }

    private func confirmLiveConnection() {
        if connectionState != .connected {
            connectionState = .connected
        }
    }

    private func startSSE(in scope: PresentationScope) {
        sseTask?.cancel()
        sseTask = Task { [weak self] in
            guard let self else {
                return
            }
            var attempt = 0
            while accepts(scope) {
                do {
                    connectionState = attempt == 0 ? .connecting : .reconnecting(
                        seconds: ReconnectPolicy.delay(forAttempt: attempt)
                    )
                    await catchUp(showErrors: false, in: scope)
                    guard accepts(scope) else { return }
                    attempt = 0
                    for try await event in await sseClient.events() {
                        guard accepts(scope) else { return }
                        switch event {
                        case .connected:
                            confirmLiveConnection()
                        case .message(let payload):
                            confirmLiveConnection()
                            let fresh = await showMessages(payload.messages, in: scope)
                            guard accepts(scope) else { return }
                            if !fresh.isEmpty {
                                unreadCount += matchedIncomingCount(in: fresh)
                                lastSyncDate = Date()
                            }
                        case .heartbeat:
                            confirmLiveConnection()
                            await catchUp(showErrors: false, in: scope)
                        case .session:
                            confirmLiveConnection()
                        case .unknown:
                            break
                        }
                    }
                    throw APIClientError.transport
                } catch is CancellationError {
                    return
                } catch {
                    guard accepts(scope) else { return }
                    attempt += 1
                    let delay = ReconnectPolicy.delay(forAttempt: attempt - 1)
                    connectionState = .reconnecting(seconds: delay)
                    try? await Task.sleep(for: .seconds(delay))
                }
            }
        }
    }

    private func matchedIncomingCount(in messages: [TimelineMessage]) -> Int {
        messages.filter {
            $0.direction == .incoming && filter.keywordFilter.matches(message: $0)
        }.count
    }
}
