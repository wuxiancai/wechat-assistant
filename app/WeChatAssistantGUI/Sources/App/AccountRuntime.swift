import Combine
import Foundation

enum TimelineSyncPolicy {
    static let initialWindow: Int64 = 86_400
    static let catchUpLookback: Int64 = 60

    static func initialSince(now: Int64) -> Int64 {
        max(0, now - initialWindow)
    }

    static func catchUpSince(
        now: Int64,
        lastMessageTime: Int64,
        lastReconciledTime: Int64,
        initialLoadComplete: Bool
    ) -> Int64 {
        if !initialLoadComplete {
            return lastMessageTime > 0
                ? max(0, lastMessageTime - catchUpLookback)
                : initialSince(now: now)
        }
        let watermark = max(lastMessageTime, lastReconciledTime)
        return watermark > 0
            ? max(0, watermark - catchUpLookback)
            : initialSince(now: now)
    }
}

@MainActor
final class AccountRuntime: ObservableObject, Identifiable {
    let id: String
    let accountID: String
    let isActive: Bool
    let account: AccountInfo
    let baseURL: URL

    @Published private(set) var messages: [TimelineMessage] = []
    @Published private(set) var connectionState: ConnectionState = .checking
    @Published private(set) var lastSyncDate: Date?
    @Published private(set) var isRefreshing = false
    @Published private(set) var unreadCount = 0
    @Published var errorMessage: String?

    private let apiClient: APIClient
    private let sseClient: SSEClient
    private let store: MessageStore
    private var sseTask: Task<Void, Never>?
    private var started = false
    private var stopped = false
    private var hasLoadedInitialData = false
    private var initialTimelineComplete = false
    private var presentationID = UUID()
    private let filterDefaults: UserDefaults
    private var notificationFilters: [MessagePaneRole: MessageKeywordFilter] = [:]

    private struct PresentationScope {
        let id: UUID
        let accountID: String
    }

    init(
        service: ManagedAccountService,
        store: MessageStore = MessageStore(),
        apiClient: APIClient? = nil,
        filterDefaults: UserDefaults = .standard
    ) {
        self.id = service.id
        self.accountID = service.account.accountID
        self.isActive = service.account.isActive
        self.account = service.accountInfo
        self.baseURL = service.baseURL
        self.filterDefaults = filterDefaults
        self.apiClient = apiClient ?? APIClient(baseURL: service.baseURL)
        self.sseClient = SSEClient(baseURL: service.baseURL)
        self.store = store
        for role in MessagePaneRole.allCases {
            notificationFilters[role] = keywordFilter(for: role)
        }
    }

    func keywordFilter(for role: MessagePaneRole) -> MessageKeywordFilter {
        MessageKeywordFilterStore.load(accountID: accountID, role: role, defaults: filterDefaults)
    }

    func saveKeywordFilter(_ filter: MessageKeywordFilter, for role: MessagePaneRole) {
        MessageKeywordFilterStore.save(filter, accountID: accountID, role: role, defaults: filterDefaults)
        notificationFilters[role] = filter
        unreadCount = 0
    }

    deinit {
        sseTask?.cancel()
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
        connectionState = .checking
        await store.configure(account: accountID)
        let scope = PresentationScope(id: presentationID, accountID: accountID)
        await loadInitialTimeline(in: scope)
        if accepts(scope) {
            startSSE(in: scope)
        }
    }

    func refresh() async {
        let scope = activeScope
        guard accepts(scope), !isRefreshing else { return }
        isRefreshing = true
        defer {
            if presentationID == scope.id { isRefreshing = false }
        }
        await catchUp(showErrors: true, in: scope)
    }

    func search(
        query: String, filter: MessageFilter, criteria: SearchCriteria
    ) async throws -> [TimelineMessage] {
        let scope = activeScope
        guard accepts(scope) else { throw CancellationError() }
        let now = Int64(Date().timeIntervalSince1970)
        let sender = criteria.trimmedSender
        let response = try await apiClient.search(
            query: query,
            since: criteria.since(now: now),
            until: now,
            limit: 500,
            chatType: filter.scope.searchValue,
            inChat: filter.talker,
            fromSender: sender.isEmpty ? nil : sender,
            fromMe: criteria.direction.fromMe,
            order: criteria.order.apiValue
        )
        guard accepts(scope) else { throw CancellationError() }
        return response.items
            .map(\.timelineMessage)
            .filter { SearchQuery.matches($0.snippet, query: query) }
    }

    func markRead() {
        unreadCount = 0
    }

    func stop() {
        stopped = true
        presentationID = UUID()
        sseTask?.cancel()
        sseTask = nil
    }

    private var activeScope: PresentationScope {
        PresentationScope(id: presentationID, accountID: accountID)
    }

    private func accepts(_ scope: PresentationScope) -> Bool {
        !stopped && !Task.isCancelled && presentationID == scope.id && accountID == scope.accountID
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
        let outcome = await loadTimeline(
            since: TimelineSyncPolicy.initialSince(now: now),
            until: now,
            maximumPages: 100,
            in: scope
        )
        guard accepts(scope) else { return }
        hasLoadedInitialData = true
        initialTimelineComplete = outcome.complete
        if outcome.complete {
            await store.markReconciled(now, forAccount: scope.accountID)
            guard accepts(scope) else { return }
        }
        if outcome.succeeded && outcome.complete {
            lastSyncDate = Date()
        }
        connectionState = .connecting
    }

    private func loadTimeline(
        since: Int64,
        until: Int64,
        maximumPages: Int,
        in scope: PresentationScope
    ) async -> (succeeded: Bool, complete: Bool) {
        var offset = 0
        for _ in 0..<maximumPages {
            guard accepts(scope) else { return (false, false) }
            do {
                let page = try await apiClient.timeline(
                    since: since,
                    until: until,
                    limit: 500,
                    offset: offset,
                    order: "asc"
                )
                _ = await showMessages(page.items, in: scope)
                guard accepts(scope) else { return (false, false) }
                if !page.paging.hasMore || page.items.isEmpty {
                    return (true, true)
                }
                offset += page.items.count
            } catch {
                guard accepts(scope) else { return (false, false) }
                errorMessage = safeErrorDescription(error)
                return (false, false)
            }
        }
        return (true, false)
    }

    private func catchUp(showErrors: Bool, in scope: PresentationScope) async {
        guard accepts(scope) else { return }
        let cursor = await store.cursorSnapshot()
        guard accepts(scope) else { return }
        let now = Int64(Date().timeIntervalSince1970)
        let since = TimelineSyncPolicy.catchUpSince(
            now: now,
            lastMessageTime: cursor.lastMessageTime,
            lastReconciledTime: cursor.lastReconciledTime,
            initialLoadComplete: initialTimelineComplete
        )
        var offset = 0
        var reachedEnd = false
        for _ in 0..<100 {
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
                    reachedEnd = true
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
        guard reachedEnd else { return }
        initialTimelineComplete = true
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
        let activeFilters = notificationFilters.values.filter(\.isActive)
        return messages.filter { message in
            message.direction == .incoming
                && (activeFilters.isEmpty || activeFilters.contains { $0.matches(message: message) })
        }.count
    }
}
