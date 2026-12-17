import AppKit
import Foundation

@MainActor
final class SetupCoordinator: ObservableObject {
    @Published private(set) var checks: [SetupCheck] = []
    @Published private(set) var isChecking = false
    @Published private(set) var completed = false
    @Published private(set) var account: AccountInfo?
    @Published private(set) var discoveredAccounts: [BackendAccountStatus] = []
    @Published private(set) var services: [ManagedAccountService] = []
    @Published private(set) var accountErrors: [String: String] = [:]
    @Published private(set) var keyScanError: String?
    @Published private(set) var needsKeyExtraction = false
    @Published private(set) var isExtractingKey = false
    @Published private(set) var wechatProcessCount = 0
    @Published private(set) var detectedWeChatVersion: String?
    @Published var selectedCheckID: SetupCheckID?
    @Published var showBlocker = false
    @Published var otherFeedback = ""
    @Published var lastError: String?

    private let backend: BackendManager

    init(backend: BackendManager) {
        self.backend = backend
    }

    var selectedCheck: SetupCheck? {
        checks.first(where: { $0.id == selectedCheckID })
    }

    var firstBlockingCheck: SetupCheck? {
        checks.first(where: { $0.state != .satisfied })
    }

    var satisfiedCount: Int {
        checks.filter { $0.state == .satisfied }.count
    }

    var canExtractKey: Bool {
        let required: [SetupCheckID] = [
            .backend,
            .sip,
            .developerTools,
            .developerGroup,
            .lldb,
            .python,
            .wechatProcess,
        ]
        return required.allSatisfy { id in
            checks.first(where: { $0.id == id })?.state == .satisfied
        }
    }

    func runChecks() async {
        guard !isChecking, !isExtractingKey else {
            return
        }
        isChecking = true
        completed = false
        lastError = nil
        discoveredAccounts = []
        services = []
        accountErrors = [:]
        keyScanError = nil
        needsKeyExtraction = false
        wechatProcessCount = 0
        detectedWeChatVersion = nil
        checks = SetupCheckID.allCases.map(Self.pendingCheck)
        update(.backend, state: .failed, summary: "正在校验")
        update(.sip, state: .failed, summary: "正在检查")
        update(.developerTools, state: .failed, summary: "正在检查")
        update(.developerGroup, state: .failed, summary: "正在检查")
        update(.lldb, state: .failed, summary: "正在检查")
        update(.python, state: .failed, summary: "正在检查")
        update(.wechatProcess, state: .failed, summary: "正在检查")

        async let backendCheck = checkBackend()
        async let sipCheck = checkSIP()
        async let developerToolsCheck = checkDeveloperTools()
        async let developerGroupCheck = checkDeveloperGroup()
        async let lldbCheck = checkCommand(
            id: .lldb,
            executable: "/usr/bin/xcrun",
            arguments: ["--find", "lldb"],
            successSummary: "LLDB 可用",
            why: "首次运行的系统条件检查需要 LLDB。",
            command: "xcode-select --install"
        )
        async let pythonCheck = checkCommand(
            id: .python,
            executable: "/usr/bin/xcrun",
            arguments: ["--find", "python3"],
            successSummary: "Python 3 可用",
            why: "首次运行的系统条件检查需要 Python 3。",
            command: "xcode-select --install"
        )
        async let wechatCheck = checkWeChatProcess()

        let preflight = await [
            backendCheck,
            sipCheck,
            developerToolsCheck,
            developerGroupCheck,
            lldbCheck,
            pythonCheck,
            wechatCheck,
        ]
        for check in preflight {
            replace(check)
        }

        if preflight.allSatisfy({ $0.state == .satisfied }) {
            await checkServiceAndData()
        } else {
            markServiceChecksNotReady()
        }

        completed = checks.allSatisfy { $0.state == .satisfied }
        if !completed {
            selectedCheckID = firstBlockingCheck?.id
        }
        isChecking = false
    }

    func presentBlocker(for id: SetupCheckID) {
        selectedCheckID = id
        otherFeedback = ""
        showBlocker = true
    }

    func presentFirstBlocker() {
        if let firstBlockingCheck {
            presentBlocker(for: firstBlockingCheck.id)
        }
    }

    func openWeChat() {
        let url = URL(fileURLWithPath: "/Applications/WeChat.app")
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.openApplication(
                at: url,
                configuration: NSWorkspace.OpenConfiguration()
            ) { [weak self] _, error in
                if let error {
                    Task { @MainActor [weak self] in
                        self?.lastError = error.localizedDescription
                    }
                }
            }
        }
    }

    func openTerminalWithCommand(_ command: String) {
        copyCommand(command)
        let terminal = URL(
            fileURLWithPath: "/System/Applications/Utilities/Terminal.app"
        )
        if FileManager.default.fileExists(atPath: terminal.path) {
            NSWorkspace.shared.openApplication(
                at: terminal,
                configuration: NSWorkspace.OpenConfiguration()
            )
        } else {
            NSWorkspace.shared.open(
                URL(fileURLWithPath: "/Applications/Utilities/Terminal.app")
            )
        }
    }

    func openSIPGuide() {
        if let url = URL(
            string: "https://support.apple.com/guide/security/system-integrity-protection-secb7ea06b49/web"
        ) {
            NSWorkspace.shared.open(url)
        }
    }

    func copyCommand(_ command: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command, forType: .string)
    }

    func markCompletedForPreview() {
        completed = true
    }

    @discardableResult
    func extractKey() async -> Bool {
        guard !isExtractingKey, !isChecking else { return false }
        guard canExtractKey else {
            lastError = "请先完成所有系统前置条件，再提取账号密钥。"
            return false
        }
        isExtractingKey = true
        lastError = nil
        defer { isExtractingKey = false }
        do {
            try await backend.extractKey(timeoutSeconds: 120)
            return true
        } catch {
            lastError = "自动密钥提取未完成：\(error.localizedDescription)"
            return false
        }
    }

    func requestDeveloperToolsInstall() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        process.arguments = ["--install"]
        do {
            try process.run()
        } catch {
            lastError = "无法打开开发工具安装授权：\(error.localizedDescription)"
        }
    }

    private func checkServiceAndData() async {
        do {
            let discovery = try await backend.discoverAccounts()
            let accounts = discovery.status.accounts.sorted { $0.accountID < $1.accountID }
            discoveredAccounts = accounts
            wechatProcessCount = discovery.status.processCount
            detectedWeChatVersion = discovery.status.wechatVersion
            keyScanError = discovery.keyScanError
            let activeWithoutKey = accounts.filter { $0.isActive && !$0.hasKey }
            needsKeyExtraction = !activeWithoutKey.isEmpty
            let readable = accounts.filter(\.hasKey)
            guard !readable.isEmpty else {
                if !activeWithoutKey.isEmpty {
                    account = nil
                    services = []
                    accountErrors = [:]
                    replace(Self.wechatLoginCheck(
                        account: nil,
                        accessibleCount: 0,
                        activeCount: accounts.filter(\.isActive).count,
                        processCount: discovery.status.processCount,
                        missingActiveCount: activeWithoutKey.count,
                        totalCount: accounts.count
                    ))
                    replace(Self.servicePending)
                    replace(Self.healthPending)
                    replace(Self.timelinePending)
                    return
                }
                throw BackendManagerError.processFailed(
                    "未发现可读取的账号密钥。请保持微信登录并运行 wx-cli key scan。"
                )
            }

            let now = Int64(Date().timeIntervalSince1970)
            var started: [ManagedAccountService] = []
            var errors: [String: String] = [:]
            for (index, item) in accounts.enumerated() where item.hasKey {
                do {
                    let service = try await backend.ensureAccountServer(
                        account: item,
                        port: BackendManager.managedPortBase + min(index, 98)
                    )
                    _ = try await APIClient(baseURL: service.baseURL).timeline(
                        since: now - 3_600,
                        until: now,
                        limit: 1
                    )
                    started.append(service)
                } catch {
                    errors[item.accountID] = error.localizedDescription
                }
            }
            services = started
            accountErrors = errors
            guard let first = started.first else {
                throw BackendManagerError.processFailed(
                    errors.values.first ?? "账号服务未能启动"
                )
            }

            let activeCount = accounts.filter(\.isActive).count
            account = first.accountInfo
            replace(Self.wechatLoginCheck(
                account: first.accountInfo,
                accessibleCount: started.count,
                activeCount: activeCount,
                processCount: discovery.status.processCount,
                missingActiveCount: activeWithoutKey.count,
                totalCount: accounts.count
            ))
            replace(Self.serviceReady(account: first.accountInfo, count: started.count))
            replace(Self.healthReady(account: first.accountInfo, count: started.count))
            replace(Self.timelineReady(count: started.count))
        } catch {
            let detail = error.localizedDescription
            replace(Self.wechatLoginCheck(
                account: nil,
                accessibleCount: 0,
                activeCount: discoveredAccounts.filter(\.isActive).count,
                processCount: wechatProcessCount,
                missingActiveCount: discoveredAccounts.filter {
                    $0.isActive && !$0.hasKey
                }.count,
                totalCount: discoveredAccounts.count
            ))
            replace(Self.serviceFailed(detail))
            replace(Self.healthFailed(detail))
            replace(Self.timelineFailed(detail))
        }
    }

    private func markServiceChecksNotReady() {
        replace(Self.wechatLoginPending)
        replace(Self.servicePending)
        replace(Self.healthPending)
        replace(Self.timelinePending)
    }

    private func checkBackend() async -> SetupCheck {
        do {
            let metadata = try await backend.validateAndPrepareBackend()
            return SetupCheck(
                id: .backend,
                state: .satisfied,
                summary: "\(metadata.name) \(metadata.version) 已校验",
                why: "GUI 通过固定版本后端读取消息。",
                risk: "版本或文件变化会导致接口不兼容。",
                steps: [],
                command: nil
            )
        } catch {
            return SetupCheck(
                id: .backend,
                state: .failed,
                summary: error.localizedDescription,
                why: "GUI 需要固定版本的 wx-cli 后端。",
                risk: "后端缺失或被替换时无法安全读取消息。",
                steps: [
                    "重新安装 App。",
                    "确认 App Resources/Backend/wx-cli 存在。",
                    "重新检测版本和 SHA-256。",
                ],
                command: nil
            )
        }
    }

    private func checkSIP() async -> SetupCheck {
        do {
            let result = try await BackendManager.runProcess(
                executable: URL(fileURLWithPath: "/usr/bin/csrutil"),
                arguments: ["status"],
                timeout: .seconds(10)
            )
            let output = result.stdout + result.stderr
            let disabled = output.localizedCaseInsensitiveContains("disabled")
            return SetupCheck(
                id: .sip,
                state: disabled ? .satisfied : .userActionRequired,
                summary: disabled ? "SIP 已关闭" : "SIP 当前已启用",
                why: "本机后端的运行条件要求关闭 SIP。",
                risk: "关闭 SIP 会降低系统保护，必须由用户理解风险后主动操作。",
                steps: disabled ? [] : [
                    "保存工作并关闭正在使用的应用。",
                    "重启 Mac 并进入 macOS Recovery。",
                    "在 Recovery 中打开终端，执行 csrutil disable。",
                    "正常重启 Mac。",
                    "重新打开 App 并点击“重新检测”。",
                ],
                command: disabled ? nil : "csrutil disable"
            )
        } catch {
            return SetupCheck(
                id: .sip,
                state: .failed,
                summary: "无法读取 SIP 状态",
                why: "后端运行前必须确认系统保护状态。",
                risk: "状态未知时不能继续。",
                steps: ["在终端运行 csrutil status，确认输出。"],
                command: "csrutil status"
            )
        }
    }

    private func checkDeveloperTools() async -> SetupCheck {
        do {
            let result = try await BackendManager.runProcess(
                executable: URL(fileURLWithPath: "/usr/sbin/DevToolsSecurity"),
                arguments: ["-status"],
                timeout: .seconds(10)
            )
            let output = result.stdout + result.stderr
            let enabled = output.localizedCaseInsensitiveContains("enabled")
            return SetupCheck(
                id: .developerTools,
                state: enabled ? .satisfied : .userActionRequired,
                summary: enabled ? "Developer Tools 已启用" : "Developer Tools 尚未启用",
                why: "首次运行需要系统调试工具支持。",
                risk: "关闭时后端无法完成准备流程。",
                steps: enabled ? [] : [
                    "打开终端。",
                    "执行下面的命令，并按系统提示完成管理员确认。",
                    "返回 App 点击“重新检测”。",
                ],
                command: enabled ? nil : "sudo DevToolsSecurity -enable"
            )
        } catch {
            return SetupCheck(
                id: .developerTools,
                state: .failed,
                summary: "无法读取 Developer Tools 状态",
                why: "首次运行需要系统调试工具支持。",
                risk: "状态未知时不能继续。",
                steps: ["安装 Xcode 或 Xcode Command Line Tools。"],
                command: "xcode-select --install"
            )
        }
    }

    private func checkDeveloperGroup() async -> SetupCheck {
        let user = ProcessInfo.processInfo.environment["USER"] ?? NSUserName()
        do {
            let result = try await BackendManager.runProcess(
                executable: URL(fileURLWithPath: "/usr/bin/id"),
                arguments: ["-Gn", user],
                timeout: .seconds(10)
            )
            let member = result.stdout.split(whereSeparator: \.isWhitespace)
                .map(String.init)
                .contains("_developer")
            return SetupCheck(
                id: .developerGroup,
                state: member ? .satisfied : .userActionRequired,
                summary: member ? "当前用户已加入 _developer 组" : "当前用户不在 _developer 组",
                why: "系统调试工具需要当前用户具备相应成员资格。",
                risk: "未加入时首次运行流程会失败。",
                steps: member ? [] : [
                    "打开终端。",
                    "执行管理员命令并完成系统确认。",
                    "注销并重新登录 macOS。",
                    "返回 App 点击“重新检测”。",
                ],
                command: member
                    ? nil
                    : "sudo dscl . append /Groups/_developer GroupMembership \(user)"
            )
        } catch {
            return SetupCheck(
                id: .developerGroup,
                state: .failed,
                summary: "无法读取用户组成员状态",
                why: "系统调试工具需要相应成员资格。",
                risk: "状态未知时不能继续。",
                steps: ["在终端运行 id -Gn，确认当前用户组。"],
                command: "id -Gn"
            )
        }
    }

    private func checkCommand(
        id: SetupCheckID,
        executable: String,
        arguments: [String],
        successSummary: String,
        why: String,
        command: String
    ) async -> SetupCheck {
        do {
            let result = try await BackendManager.runProcess(
                executable: URL(fileURLWithPath: executable),
                arguments: arguments,
                timeout: .seconds(10)
            )
            let available = result.status == 0
            return SetupCheck(
                id: id,
                state: available ? .satisfied : .userActionRequired,
                summary: available ? successSummary : "\(id.title) 不可用",
                why: why,
                risk: "缺少时首次运行流程无法继续。",
                steps: available ? [] : [
                    "打开终端。",
                    "执行安装命令。",
                    "完成安装后返回 App 点击“重新检测”。",
                ],
                command: available ? nil : command
            )
        } catch {
            return SetupCheck(
                id: id,
                state: .failed,
                summary: "\(id.title) 检测失败",
                why: why,
                risk: "状态未知时不能继续。",
                steps: ["执行安装命令并重新检测。"],
                command: command
            )
        }
    }

    private func checkWeChatProcess() async -> SetupCheck {
        do {
            let result = try await BackendManager.runProcess(
                executable: URL(fileURLWithPath: "/usr/bin/pgrep"),
                arguments: ["-x", "WeChat"],
                timeout: .seconds(10)
            )
            let pids = result.stdout
                .split(whereSeparator: \.isWhitespace)
                .compactMap { Int32($0) }
            let running = result.status == 0 && !pids.isEmpty
            return SetupCheck(
                id: .wechatProcess,
                state: running ? .satisfied : .userActionRequired,
                summary: running ? "检测到 \(pids.count) 个微信进程" : "微信未运行",
                why: "本机消息服务需要所有需要读取的微信实例保持运行并完成同步。",
                risk: "微信退出时无法读取新的本机消息。",
                steps: running ? [] : [
                    "点击“打开微信”。",
                    "完成登录并保持微信运行。",
                    "返回 App 点击“重新检测”。",
                ],
                command: nil
            )
        } catch {
            return SetupCheck(
                id: .wechatProcess,
                state: .failed,
                summary: "无法检查微信进程",
                why: "本机消息服务需要微信保持运行。",
                risk: "状态未知时不能继续。",
                steps: ["确认微信已安装并手动打开。"],
                command: nil
            )
        }
    }

    private func replace(_ check: SetupCheck) {
        if let index = checks.firstIndex(where: { $0.id == check.id }) {
            checks[index] = check
        } else {
            checks.append(check)
        }
    }

    private func update(
        _ id: SetupCheckID,
        state: SetupCheckState,
        summary: String
    ) {
        guard let index = checks.firstIndex(where: { $0.id == id }) else {
            return
        }
        var check = checks[index]
        check.state = state
        check.summary = summary
        checks[index] = check
    }

    private static func pendingCheck(_ id: SetupCheckID) -> SetupCheck {
        SetupCheck(
            id: id,
            state: .failed,
            summary: "等待检测",
            why: "",
            risk: "",
            steps: [],
            command: nil
        )
    }

    private static func serviceReady(account: AccountInfo?, count: Int) -> SetupCheck {
        SetupCheck(
            id: .service,
            state: .satisfied,
            summary: "\(count) 个账号服务已就绪",
            why: "GUI 通过本机 HTTP/SSE 服务读取消息。",
            risk: "服务中断时消息会暂停更新。",
            steps: [],
            command: nil
        )
    }

    private static func wechatLoginCheck(
        account: AccountInfo?,
        accessibleCount: Int,
        activeCount: Int,
        processCount: Int,
        missingActiveCount: Int,
        totalCount: Int
    ) -> SetupCheck {
        let needsExtraction = missingActiveCount > 0
        let complete = account != nil && !needsExtraction
        let summary: String
        if needsExtraction, let account {
            summary = "\(account.name) 可读 · \(activeCount) 个活跃账号中 \(missingActiveCount) 个缺少可用密钥"
        } else if needsExtraction {
            summary = "\(activeCount) 个活跃账号缺少可用密钥"
        } else if let account {
            summary = "\(account.name) 可读 · 检测到 \(processCount) 个微信进程，\(activeCount) 个活跃 / \(totalCount) 个账号，\(accessibleCount) 个可读"
        } else {
            summary = "尚未识别可读取的微信账号"
        }
        let steps: [String]
        if complete {
            steps = []
        } else if needsExtraction {
            steps = [
                "确认前面的系统条件已全部满足。",
                "点击“自动提取密钥”，App 会自动运行 wx-cli key extract --timeout 120。",
                "微信会短暂退出并重新打开，请按提示登录需要读取的账号。",
                "提取完成后 App 会自动重新检测并启动本机消息服务。",
            ]
        } else {
            steps = [
                "打开微信。",
                "完成登录并保持微信运行。",
                "返回 App 点击“重新检测”。",
            ]
        }
        return SetupCheck(
            id: .wechatLogin,
            state: complete ? .satisfied : .userActionRequired,
            summary: summary,
            why: "本机服务需要识别所有已登录微信账号，并在首次使用时准备数据库读取条件。",
            risk: "自动提取密钥会短暂退出并重新打开微信，需要用户重新登录；不会发送或修改消息。",
            steps: steps,
            command: needsExtraction ? "wx-cli key extract --timeout 120" : nil
        )
    }

    private static let wechatLoginPending = SetupCheck(
        id: .wechatLogin,
        state: .userActionRequired,
        summary: "等待本机服务识别账号",
        why: "本机服务需要当前微信账号完成登录。",
        risk: "未登录时无法读取消息。",
        steps: ["先完成其他检查项。"],
        command: nil
    )

    private static func serviceFailed(_ detail: String) -> SetupCheck {
        SetupCheck(
            id: .service,
            state: .failed,
            summary: "本机服务启动失败",
            why: "GUI 需要固定版本的本机服务。",
            risk: "服务不可用时无法读取消息。",
            steps: ["检查下方诊断信息。", "修复后点击“重新检测”。"],
            command: nil
        )
    }

    private static let servicePending = SetupCheck(
        id: .service,
        state: .userActionRequired,
        summary: "等待系统条件全部满足",
        why: "系统条件满足后才能启动本机服务。",
        risk: "服务未启动时消息无法加载。",
        steps: ["先完成其他检查项。"],
        command: nil
    )

    private static func healthReady(account: AccountInfo?, count: Int) -> SetupCheck {
        SetupCheck(
            id: .health,
            state: .satisfied,
            summary: "\(count) 个账号健康检查通过",
            why: "确认后端、账号和接口均已就绪。",
            risk: "健康检查失败时不能显示消息。",
            steps: [],
            command: nil
        )
    }

    private static func healthFailed(_ detail: String) -> SetupCheck {
        SetupCheck(
            id: .health,
            state: .failed,
            summary: "健康检查失败",
            why: "确认后端和账号就绪。",
            risk: "接口不可用时无法加载消息。",
            steps: ["检查服务状态和本机后端日志。"],
            command: nil
        )
    }

    private static let healthPending = SetupCheck(
        id: .health,
        state: .userActionRequired,
        summary: "等待本机服务启动",
        why: "确认后端、账号和接口均已就绪。",
        risk: "健康检查失败时不能显示消息。",
        steps: ["先启动本机服务。"],
        command: nil
    )

    private static func timelineReady(count: Int) -> SetupCheck {
        SetupCheck(
            id: .timeline,
            state: .satisfied,
            summary: "\(count) 个账号消息读取正常",
            why: "确认 GUI 可以读取 timeline。",
            risk: "读取失败时消息列表为空。",
            steps: [],
            command: nil
        )
    }

    private static func timelineFailed(_ detail: String) -> SetupCheck {
        SetupCheck(
            id: .timeline,
            state: .failed,
            summary: "消息读取失败",
            why: "确认账号数据可读取。",
            risk: "无法显示消息。",
            steps: ["检查微信状态、后端诊断和账号。"],
            command: nil
        )
    }

    private static let timelinePending = SetupCheck(
        id: .timeline,
        state: .userActionRequired,
        summary: "等待消息服务就绪",
        why: "确认 GUI 可以读取 timeline。",
        risk: "读取失败时消息列表为空。",
        steps: ["先完成其他检查项。"],
        command: nil
    )
}
