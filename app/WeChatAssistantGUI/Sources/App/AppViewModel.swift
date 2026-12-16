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
    @Published var filter = MessageFilter()
    @Published var selectedMessage: TimelineMessage?
    @Published var showInspector = false
    @Published var showSetup = false
    @Published var searchText = ""
    @Published var isRemoteSearchActive = false
    @Published var errorMessage: String?

    let setup: SetupCoordinator

    private let backend: BackendManager
    private let apiClient: APIClient
    private let sseClient: SSEClient
    private let store: MessageStore
    private var sseTask: Task<Void, Never>?
    private var started = false
    private var hasLoadedInitialData = false

    init() {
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
        self.backend = backend
        self.apiClient = apiClient
        self.sseClient = sseClient
        self.store = store
        self.setup = setup
    }

    deinit {
        sseTask?.cancel()
    }

    var displayedMessages: [TimelineMessage] {
        filter.apply(to: isRemoteSearchActive ? remoteSearchResults : messages)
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
        guard !started else {
            return
        }
        started = true
        connectionState = .checking
        await setup.runChecks()
        showSetup = !setup.completed
        guard setup.completed else {
            connectionState = .notReady
            return
        }
        currentAccount = setup.account
        if let account = setup.account {
            await store.configure(account: account.wxid)
        }
        await loadInitialTimeline()
        startSSE()
    }

    func recheckSetup() async {
        connectionState = .checking
        await setup.runChecks()
        showSetup = !setup.completed
        if setup.completed {
            currentAccount = setup.account
            if let account = setup.account {
                await store.configure(account: account.wxid)
            }
            await loadInitialTimeline()
            startSSE()
        } else {
            connectionState = .notReady
        }
    }

    func refresh() async {
        guard setup.completed else {
            showSetup = true
            return
        }
        isRefreshing = true
        defer { isRefreshing = false }
        await catchUp(showErrors: true)
    }

    func submitSearch() async {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            clearSearch()
            return
        }
        do {
            let now = Int64(Date().timeIntervalSince1970)
            let response = try await apiClient.search(
                query: query,
                since: now - 30 * 86_400,
                until: now,
                limit: 100
            )
            remoteSearchResults = response.items.map(\.timelineMessage)
            isRemoteSearchActive = true
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func clearSearch() {
        searchText = ""
        filter.localQuery = ""
        remoteSearchResults = []
        isRemoteSearchActive = false
    }

    func resetFilters() {
        filter = MessageFilter()
        clearSearch()
    }

    func select(_ message: TimelineMessage) {
        selectedMessage = message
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

    private func loadInitialTimeline() async {
        let now = Int64(Date().timeIntervalSince1970)
        let since = now - 86_400
        await loadTimeline(since: since, until: now, maximumPages: 10)
        hasLoadedInitialData = true
        await store.markReconciled(now)
        lastSyncDate = Date()
        connectionState = .connecting
    }

    private func loadTimeline(
        since: Int64,
        until: Int64,
        maximumPages: Int
    ) async {
        var offset = 0
        for _ in 0..<maximumPages {
            do {
                let page = try await apiClient.timeline(
                    since: since,
                    until: until,
                    limit: 500,
                    offset: offset,
                    order: "asc"
                )
                let fresh = await store.merge(page.items)
                if !fresh.isEmpty {
                    messages = await store.allMessages()
                }
                if !page.paging.hasMore || page.items.isEmpty {
                    break
                }
                offset += page.items.count
            } catch {
                errorMessage = error.localizedDescription
                break
            }
        }
    }

    private func catchUp(showErrors: Bool) async {
        let cursor = await store.cursorSnapshot()
        let now = Int64(Date().timeIntervalSince1970)
        let watermark = max(cursor.lastMessageTime, cursor.lastReconciledTime)
        let since = watermark > 0
            ? max(0, watermark - 60)
            : now - 86_400
        var offset = 0
        for _ in 0..<20 {
            do {
                let page = try await apiClient.timeline(
                    since: since,
                    until: now,
                    limit: 500,
                    offset: offset,
                    order: "asc"
                )
                let fresh = await store.merge(page.items)
                if !fresh.isEmpty {
                    messages = await store.allMessages()
                    if hasLoadedInitialData {
                        unreadCount += fresh.filter { $0.direction == .incoming }.count
                    }
                }
                if !page.paging.hasMore || page.items.isEmpty {
                    break
                }
                offset += page.items.count
            } catch {
                if showErrors {
                    errorMessage = error.localizedDescription
                }
                connectionState = .unavailable(error.localizedDescription)
                return
            }
        }
        await store.markReconciled(now)
        lastSyncDate = Date()
        errorMessage = nil
    }

    private func startSSE() {
        sseTask?.cancel()
        sseTask = Task { [weak self] in
            guard let self else {
                return
            }
            var attempt = 0
            while !Task.isCancelled {
                do {
                    connectionState = attempt == 0 ? .connecting : .reconnecting(
                        seconds: ReconnectPolicy.delay(forAttempt: attempt)
                    )
                    await catchUp(showErrors: false)
                    connectionState = .connected
                    attempt = 0
                    for try await event in await sseClient.events() {
                        try Task.checkCancellation()
                        switch event {
                        case .message(let payload):
                            let fresh = await store.merge(payload.messages)
                            if !fresh.isEmpty {
                                messages = await store.allMessages()
                                unreadCount += fresh.filter { $0.direction == .incoming }.count
                                lastSyncDate = Date()
                            }
                        case .heartbeat:
                            await catchUp(showErrors: false)
                        case .session, .unknown:
                            break
                        }
                    }
                    throw APIClientError.transport("SSE 连接结束")
                } catch is CancellationError {
                    return
                } catch {
                    attempt += 1
                    let delay = ReconnectPolicy.delay(forAttempt: attempt - 1)
                    connectionState = .reconnecting(seconds: delay)
                    try? await Task.sleep(for: .seconds(delay))
                }
            }
        }
    }
}
