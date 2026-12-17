import CryptoKit
import Foundation

enum BackendManagerError: LocalizedError {
    case metadataMissing
    case binaryMissing
    case hashMismatch(expected: String, actual: String)
    case versionMismatch(expected: String, actual: String)
    case processFailed(String)
    case processTimeout
    case serviceIncompatible(String)
    case serviceNotReady

    var errorDescription: String? {
        switch self {
        case .metadataMissing:
            "内置后端版本信息缺失。"
        case .binaryMissing:
            "未找到 wx-cli 后端。"
        case .hashMismatch:
            "内置后端完整性校验失败。"
        case .versionMismatch(let expected, let actual):
            "后端版本不匹配：需要 \(expected)，当前 \(actual)。"
        case .processFailed(let detail):
            "后端命令执行失败：\(detail)"
        case .processTimeout:
            "后端命令执行超时。"
        case .serviceIncompatible(let detail):
            "本机服务版本或账号不兼容：\(detail)"
        case .serviceNotReady:
            "本机服务启动后未进入就绪状态。"
        }
    }
}

struct ProcessResult: Sendable {
    let status: Int32
    let stdout: String
    let stderr: String
}

private final class ProcessHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var timedOut = false

    func set(_ process: Process) {
        lock.lock()
        self.process = process
        let timeout = timedOut
        lock.unlock()
        if timeout {
            process.terminate()
        }
    }

    func terminateForTimeout() {
        lock.lock()
        timedOut = true
        let process = process
        lock.unlock()
        if process?.isRunning == true {
            process?.terminate()
        }
    }

    var didTimeOut: Bool {
        lock.lock()
        defer { lock.unlock() }
        return timedOut
    }
}

actor BackendManager {
    static let managedPortBase = 9101
    static let metadataFallback = BackendMetadata(
        name: "wx-cli",
        version: "0.7.4",
        commit: "6da4a37873186155ca1f20aeffbb3a54ff9e157c",
        builtAt: "2026-12-17",
        source: "https://github.com/pandorafuture/wx-cli",
        binarySHA256: "7cfb3b4c9f6cd8a5ae2bb4be0e5b6f6a7035fed11484e65ecf76dbd04c0eebbb",
        serverURL: "http://127.0.0.1:9100"
    )

    private let fileManager = FileManager.default
    private var installedBinary: URL?
    private var metadata: BackendMetadata?

    func validateAndPrepareBackend() async throws -> BackendMetadata {
        if let metadata, installedBinary != nil {
            return metadata
        }
        let metadata = try loadMetadata()
        let source = try await locateSourceBinary()
        let data = try Data(contentsOf: source)
        let actualHash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard actualHash == metadata.binarySHA256 else {
            throw BackendManagerError.hashMismatch(
                expected: metadata.binarySHA256,
                actual: actualHash
            )
        }

        let directory = try applicationSupportDirectory()
            .appendingPathComponent("backend/\(metadata.version)", isDirectory: true)
        try fileManager.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let destination = directory.appendingPathComponent("wx-cli")
        if !fileManager.fileExists(atPath: destination.path)
            || (try? Data(contentsOf: destination)) != data {
            let temporary = directory.appendingPathComponent(".wx-cli-\(UUID().uuidString)")
            try data.write(to: temporary, options: .atomic)
            try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: temporary.path)
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.moveItem(at: temporary, to: destination)
        }

        let result = try await runProcess(
            executable: destination,
            arguments: ["--version"],
            timeout: .seconds(15)
        )
        guard result.status == 0, result.stdout.contains(metadata.version) else {
            throw BackendManagerError.versionMismatch(
                expected: metadata.version,
                actual: result.stdout.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
            )
        }
        self.metadata = metadata
        installedBinary = destination
        return metadata
    }

    func installedExecutable() async throws -> URL {
        _ = try await validateAndPrepareBackend()
        guard let installedBinary else {
            throw BackendManagerError.binaryMissing
        }
        return installedBinary
    }

    func backendStatus() async throws -> BackendStatusResponse {
        let executable = try await installedExecutable()
        let result = try await runProcess(
            executable: executable,
            arguments: ["status", "--format", "json"],
            timeout: .seconds(20)
        )
        guard result.status == 0 else {
            throw BackendManagerError.processFailed(result.stderr)
        }
        do {
            return try JSONDecoder().decode(
                BackendStatusResponse.self,
                from: Data(result.stdout.utf8)
            )
        } catch {
            throw BackendManagerError.processFailed("账号状态返回格式无效")
        }
    }

    func discoverAccounts(refreshKeys: Bool = true) async throws -> BackendDiscoveryResult {
        var status = try await backendStatus()
        var keyScanError: String?
        if refreshKeys && needsKeyScan(status) {
            let executable = try await installedExecutable()
            do {
                let result = try await runProcess(
                    executable: executable,
                    arguments: ["key", "scan"],
                    timeout: .seconds(180)
                )
                if result.status != 0 {
                    keyScanError = "自动扫描密钥失败，退出码 \(result.status)"
                }
            } catch {
                keyScanError = "自动扫描密钥失败"
            }
            status = try await backendStatus()
        }
        status = BackendStatusResponse(
            wechatRunning: status.wechatRunning,
            wechatPIDs: status.wechatPIDs,
            wechatVersion: status.wechatVersion,
            accounts: status.accounts.sorted { $0.accountID < $1.accountID }
        )
        return BackendDiscoveryResult(status: status, keyScanError: keyScanError)
    }

    func ensureAccountServer(
        account: BackendAccountStatus,
        port: Int
    ) async throws -> ManagedAccountService {
        let metadata = try await validateAndPrepareBackend()
        if let reused = try? await reusableDefaultServer(account: account, metadata: metadata) {
            return reused
        }
        let executable = try await installedExecutable()
        let runtimeRoot = try accountRuntimeDirectory(accountID: account.accountID)
        let existing = try await serverStatus(runtimeRoot: runtimeRoot)

        let baseURL: URL
        if existing.ready {
            if let version = existing.cliVersion, !version.contains(metadata.version) {
                throw BackendManagerError.serviceIncompatible(version)
            }
            if let current = existing.currentAccount, !matches(current, account: account) {
                throw BackendManagerError.serviceIncompatible(
                    "服务已绑定其他账号 \(current.name)"
                )
            }
            guard let rawURL = existing.baseURL,
                  let existingURL = URL(string: rawURL),
                  LocalHTTPPolicy.permits(existingURL) else {
                throw BackendManagerError.serviceIncompatible("现有服务地址无效")
            }
            baseURL = existingURL
        } else {
            let result = try await runProcess(
                executable: executable,
                arguments: [
                    "server", "run",
                    "--account", account.accountID,
                    "--host", "127.0.0.1",
                    "--port", String(port),
                    "--poll-ms", "1000",
                    "--runtime-root", runtimeRoot.path,
                ],
                timeout: .seconds(60)
            )
            guard result.status == 0 else {
                throw BackendManagerError.processFailed(result.stderr)
            }
            guard let startedURL = URL(string: "http://127.0.0.1:\(port)"),
                  LocalHTTPPolicy.permits(startedURL) else {
                throw BackendManagerError.serviceNotReady
            }
            baseURL = startedURL
        }
        let client = APIClient(baseURL: baseURL)
        let health = try await waitForHealth(client: client)
        guard let currentAccount = health.currentAccount,
              matches(currentAccount, account: account) else {
            throw BackendManagerError.serviceIncompatible("服务账号与管理目标不一致")
        }
        return ManagedAccountService(
            account: account,
            baseURL: baseURL,
            runtimeRoot: runtimeRoot
        )
    }

    private func reusableDefaultServer(
        account: BackendAccountStatus,
        metadata: BackendMetadata
    ) async throws -> ManagedAccountService? {
        let existing = try await serverStatus(runtimeRoot: nil)
        guard existing.ready,
              let version = existing.cliVersion, version.contains(metadata.version),
              let current = existing.currentAccount, matches(current, account: account),
              let rawURL = existing.baseURL,
              let baseURL = URL(string: rawURL),
              LocalHTTPPolicy.permits(baseURL) else {
            return nil
        }
        let health = try await APIClient(baseURL: baseURL).health()
        guard health.ready,
              let current = health.currentAccount,
              matches(current, account: account) else {
            return nil
        }
        return ManagedAccountService(
            account: account,
            baseURL: baseURL,
            runtimeRoot: nil
        )
    }

    private func serverStatus(runtimeRoot: URL?) async throws -> ServerStatusReport {
        let executable = try await installedExecutable()
        var arguments = ["server", "status", "--format", "json"]
        if let runtimeRoot {
            arguments.append(contentsOf: ["--runtime-root", runtimeRoot.path])
        }
        let result = try await runProcess(
            executable: executable,
            arguments: arguments,
            timeout: .seconds(20)
        )
        guard result.status == 0 else {
            throw BackendManagerError.processFailed(result.stderr)
        }
        do {
            return try JSONDecoder().decode(
                ServerStatusReport.self,
                from: Data(result.stdout.utf8)
            )
        } catch {
            throw BackendManagerError.processFailed("server status 返回格式无效")
        }
    }

    private func waitForHealth(client: APIClient) async throws -> HealthResponse {
        let deadline = ContinuousClock.now + .seconds(30)
        var lastError: Error?
        while ContinuousClock.now < deadline {
            do {
                let health = try await client.health()
                if health.ready {
                    return health
                }
            } catch {
                lastError = error
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
        if let lastError {
            throw BackendManagerError.processFailed(lastError.localizedDescription)
        }
        throw BackendManagerError.serviceNotReady
    }

    private func needsKeyScan(_ status: BackendStatusResponse) -> Bool {
        guard status.wechatRunning else { return false }
        let cutoff = Int64(Date().timeIntervalSince1970) - 7 * 86_400
        return status.accounts.contains { account in
            !account.hasKey
                && (account.isActive || (account.lastActivity ?? 0) >= cutoff)
        }
    }

    private func matches(_ current: AccountInfo, account: BackendAccountStatus) -> Bool {
        current.wxid == account.baseWxid || current.wxid == account.accountID
    }

    private func accountRuntimeDirectory(accountID: String) throws -> URL {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
        let safeID = accountID.unicodeScalars.map { scalar in
            allowed.contains(scalar) ? String(scalar) : "_"
        }.joined()
        let base = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = base
            .appendingPathComponent("WeChatAssistantGUI/accounts/\(safeID)/server", isDirectory: true)
        try fileManager.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        return directory
    }

    func runDiagnosticCommand(
        executable: URL,
        arguments: [String],
        timeout: Duration = .seconds(10)
    ) async throws -> ProcessResult {
        try await Self.runProcess(
            executable: executable,
            arguments: arguments,
            timeout: timeout
        )
    }

    nonisolated static func runProcess(
        executable: URL,
        arguments: [String],
        timeout: Duration
    ) async throws -> ProcessResult {
        let handle = ProcessHandle()
        return try await withThrowingTaskGroup(of: ProcessResult.self) { group in
            group.addTask {
                try await withCheckedThrowingContinuation { continuation in
                    DispatchQueue.global(qos: .userInitiated).async {
                        let process = Process()
                        process.executableURL = executable
                        process.arguments = arguments
                        let stdout = Pipe()
                        let stderr = Pipe()
                        process.standardOutput = stdout
                        process.standardError = stderr
                        process.standardInput = FileHandle.nullDevice
                        process.terminationHandler = { process in
                            let output = stdout.fileHandleForReading.readDataToEndOfFile()
                            let error = stderr.fileHandleForReading.readDataToEndOfFile()
                            continuation.resume(
                                returning: ProcessResult(
                                    status: process.terminationStatus,
                                    stdout: String(data: output, encoding: .utf8) ?? "",
                                    stderr: String(data: error, encoding: .utf8) ?? ""
                                )
                            )
                        }
                        do {
                            try process.run()
                            handle.set(process)
                        } catch {
                            continuation.resume(throwing: error)
                        }
                    }
                }
            }
            group.addTask {
                try await Task.sleep(for: timeout)
                handle.terminateForTimeout()
                throw BackendManagerError.processTimeout
            }
            do {
                let result = try await group.next()!
                group.cancelAll()
                return result
            } catch {
                group.cancelAll()
                throw error
            }
        }
    }

    private func loadMetadata() throws -> BackendMetadata {
        if let resourceURL = Bundle.main.resourceURL {
            for candidate in ["Backend/version.json", "version.json"] {
                let url = resourceURL.appendingPathComponent(candidate)
                if fileManager.fileExists(atPath: url.path) {
                    do {
                        return try JSONDecoder().decode(
                            BackendMetadata.self,
                            from: Data(contentsOf: url)
                        )
                    } catch {
                        throw BackendManagerError.metadataMissing
                    }
                }
            }
        }
        #if DEBUG
        return Self.metadataFallback
        #else
        throw BackendManagerError.metadataMissing
        #endif
    }

    private func locateSourceBinary() async throws -> URL {
        if let resourceURL = Bundle.main.resourceURL {
            for candidate in ["Backend/wx-cli", "wx-cli"] {
                let url = resourceURL.appendingPathComponent(candidate)
                if fileManager.isExecutableFile(atPath: url.path) {
                    return url
                }
            }
        }
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["WXCLI_BINARY_PATH"],
           fileManager.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        let candidates = [
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".local/bin/wx-cli"),
            URL(fileURLWithPath: "/opt/homebrew/bin/wx-cli"),
            URL(fileURLWithPath: "/usr/local/bin/wx-cli"),
        ]
        if let candidate = candidates.first(where: {
            fileManager.isExecutableFile(atPath: $0.path)
        }) {
            return candidate
        }
        if let result = try? await Self.runProcess(
            executable: URL(fileURLWithPath: "/usr/bin/env"),
            arguments: ["which", "wx-cli"],
            timeout: .seconds(5)
        ), result.status == 0 {
            let path = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            if fileManager.isExecutableFile(atPath: path) {
                return URL(fileURLWithPath: path)
            }
        }
        #endif
        throw BackendManagerError.binaryMissing
    }

    private func applicationSupportDirectory() throws -> URL {
        let base = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = base.appendingPathComponent("WeChatAssistantGUI", isDirectory: true)
        try fileManager.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        return directory
    }

    private func runProcess(
        executable: URL,
        arguments: [String],
        timeout: Duration
    ) async throws -> ProcessResult {
        try await Self.runProcess(
            executable: executable,
            arguments: arguments,
            timeout: timeout
        )
    }
}
