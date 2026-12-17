import Combine
import Foundation

struct AccountSlot: Identifiable {
    let account: BackendAccountStatus
    let runtime: AccountRuntime?
    let error: String?

    var id: String { account.accountID }
    var title: String { account.displayName ?? account.accountID }
}

@MainActor
final class AppViewModel: ObservableObject {
    @Published private(set) var slots: [AccountSlot] = []
    @Published var selectedAccountID: String?
    @Published var showSetup = false
    @Published var errorMessage: String?
    @Published private(set) var isCheckingSetup = false

    let setup: SetupCoordinator

    private let backend: BackendManager
    private var started = false
    private var runtimeSubscriptions: [AnyCancellable] = []
    private var synchronizedKeywordFilter = MessageKeywordFilterStore.load()

    init() {
        let backend = BackendManager()
        self.backend = backend
        self.setup = SetupCoordinator(backend: backend)
    }

    init(backend: BackendManager, setup: SetupCoordinator) {
        self.backend = backend
        self.setup = setup
    }

    var selectedSlot: AccountSlot? {
        slots.first(where: { $0.id == selectedAccountID })
    }

    var selectedRuntime: AccountRuntime? {
        selectedSlot?.runtime
    }

    var currentAccount: AccountInfo? {
        selectedSlot?.account.accountInfo
    }

    var connectionState: ConnectionState {
        if isCheckingSetup { return .checking }
        if let runtime = selectedRuntime {
            return runtime.connectionState
        }
        if let error = selectedSlot?.error {
            return .unavailable(error)
        }
        return .notReady
    }

    var lastSyncText: String {
        selectedRuntime?.lastSyncText ?? "尚未同步"
    }

    var unreadCount: Int {
        slots.compactMap { $0.runtime?.unreadCount }.reduce(0, +)
    }

    var readableAccountCount: Int {
        slots.filter { $0.runtime != nil }.count
    }

    var activeDiscoveredAccountCount: Int {
        slots.filter(\.account.isActive).count
    }

    var connectedAccountCount: Int {
        slots.filter { slot in
            guard let runtime = slot.runtime else { return false }
            return runtime.connectionState == .connected
        }.count
    }

    var wechatProcessCount: Int {
        setup.wechatProcessCount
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

        stopRuntimes()
        slots = []
        selectedAccountID = nil
        errorMessage = nil
        showSetup = false

        await setup.runChecks()
        guard !setup.discoveredAccounts.isEmpty else {
            showSetup = !setup.completed
            return
        }

        let services = Dictionary(uniqueKeysWithValues: setup.services.map { ($0.id, $0) })
        var newSlots: [AccountSlot] = []
        for account in setup.discoveredAccounts {
            if let service = services[account.id] {
                let runtime = AccountRuntime(service: service)
                observe(runtime)
                newSlots.append(AccountSlot(account: account, runtime: runtime, error: nil))
            } else {
                let message = account.hasKey
                    ? (setup.accountErrors[account.id] ?? "账号服务未启动")
                    : (setup.keyScanError ?? "未保存可用密钥")
                newSlots.append(AccountSlot(account: account, runtime: nil, error: message))
            }
        }

        slots = newSlots
        selectedAccountID = newSlots.first(where: {
            $0.runtime != nil && $0.account.isActive
        })?.id
            ?? newSlots.first(where: { $0.runtime != nil })?.id
            ?? newSlots.first?.id

        let runtimes = newSlots.compactMap(\.runtime)
        guard !runtimes.isEmpty else {
            showSetup = true
            errorMessage = setup.keyScanError
            return
        }

        for runtime in runtimes {
            await runtime.start()
        }
        if !setup.completed {
            showSetup = true
        }
    }

    func selectAccount(_ id: String) {
        guard slots.contains(where: { $0.id == id }) else { return }
        selectedAccountID = id
    }

    func refresh() async {
        guard let runtime = selectedRuntime else {
            showSetup = true
            return
        }
        await runtime.refresh()
    }

    func refreshAll() async {
        for runtime in slots.compactMap(\.runtime) {
            await runtime.refresh()
        }
    }

    func markRead() {
        selectedRuntime?.markRead()
    }

    func markAllRead() {
        for runtime in slots.compactMap(\.runtime) {
            runtime.markRead()
        }
    }

    func openSetup() {
        showSetup = true
    }

    func stop() {
        stopRuntimes()
    }

    private func stopRuntimes() {
        for slot in slots {
            slot.runtime?.stop()
        }
        for subscription in runtimeSubscriptions {
            subscription.cancel()
        }
        runtimeSubscriptions.removeAll()
    }

    private func observe(_ runtime: AccountRuntime) {
        runtime.objectWillChange
            .sink { [weak self, weak runtime] _ in
                Task { @MainActor [weak self, weak runtime] in
                    guard let self, let runtime else { return }
                    let keywordFilter = runtime.filter.keywordFilter
                    if keywordFilter != self.synchronizedKeywordFilter {
                        self.synchronizedKeywordFilter = keywordFilter
                        for slot in self.slots {
                            guard let other = slot.runtime, other !== runtime else { continue }
                            if other.filter.keywordFilter != keywordFilter {
                                other.filter.keywordFilter = keywordFilter
                            }
                        }
                    }
                    self.objectWillChange.send()
                }
            }
            .store(in: &runtimeSubscriptions)
    }
}
