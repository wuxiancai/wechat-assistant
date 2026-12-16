import Foundation

enum BackendManagerError: LocalizedError {
    case binaryMissing
    case versionMismatch(expected: String, actual: String)
    case processFailed(String)
    case processTimeout
    case serviceIncompatible(String)
    case serviceNotReady

    var errorDescription: String? {
        switch self {
        case .binaryMissing:
            "未找到系统安装的 wx-cli。请将它安装到 ~/.local/bin、Homebrew 路径或当前 Shell 的 PATH 中。"
        case .versionMismatch(let expected, let actual):
            "系统 wx-cli 版本不匹配：需要 \(expected)，当前 \(actual)。"
        case .processFailed(let detail):
            "wx-cli 命令执行失败：\(detail)"
        case .processTimeout:
            "wx-cli 命令执行超时。"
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
    static let requiredMetadata = BackendMetadata(
        name: "wx-cli",
        version: "0.7.4",
        commit: "6da4a37873186155ca1f20aeffbb3a54ff9e157c",
        builtAt: "2026-12-16",
        source: "https://github.com/pandorafuture/wx-cli",
        serverURL: "http://127.0.0.1:9100"
    )

    private let fileManager = FileManager.default

    func validateInstalledBackend() async throws -> BackendMetadata {
        let executable = try await installedExecutable()
        let result = try await runProcess(
            executable: executable,
            arguments: ["--version"],
            timeout: .seconds(15)
        )
        guard result.status == 0 else {
            let detail = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw BackendManagerError.processFailed(
                detail.isEmpty ? "wx-cli --version 返回退出码 \(result.status)" : detail
            )
        }
        guard Self.versionOutputMatches(result.stdout) else {
            throw BackendManagerError.versionMismatch(
                expected: Self.requiredMetadata.version,
                actual: result.stdout.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
            )
        }
        return Self.requiredMetadata
    }

    func installedExecutable() async throws -> URL {
        let environment = ProcessInfo.processInfo.environment
        let candidates = Self.standardExecutableCandidates(
            homeDirectory: fileManager.homeDirectoryForCurrentUser,
            environment: environment
        )
        for candidate in candidates where fileManager.isExecutableFile(atPath: candidate.path) {
            return candidate
        }

        if let result = try? await Self.runProcess(
            executable: URL(fileURLWithPath: "/bin/zsh"),
            arguments: ["-lc", "command -v wx-cli"],
            timeout: .seconds(5)
        ), result.status == 0 {
            let path = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            let url = URL(fileURLWithPath: path).standardizedFileURL
            if path.hasPrefix("/"), fileManager.isExecutableFile(atPath: url.path) {
                return url
            }
        }
        throw BackendManagerError.binaryMissing
    }

    func serverStatus() async throws -> ServerStatusReport {
        let executable = try await installedExecutable()
        let result = try await runProcess(
            executable: executable,
            arguments: ["server", "status", "--format", "json"],
            timeout: .seconds(20)
        )
        guard result.status == 0 else {
            throw BackendManagerError.processFailed(result.stderr)
        }
        let data = Data(result.stdout.utf8)
        do {
            return try JSONDecoder().decode(ServerStatusReport.self, from: data)
        } catch {
            throw BackendManagerError.processFailed("server status 返回格式无效")
        }
    }

    func ensureServer(apiClient: APIClient) async throws -> HealthResponse {
        let metadata = try await validateInstalledBackend()
        let status = try await serverStatus()
        if status.ready, let version = status.cliVersion, !version.contains(metadata.version) {
            throw BackendManagerError.serviceIncompatible(version)
        }
        if !status.ready {
            let executable = try await installedExecutable()
            let result = try await runProcess(
                executable: executable,
                arguments: ["server", "run", "--poll-ms", "1000"],
                timeout: .seconds(45)
            )
            guard result.status == 0 else {
                throw BackendManagerError.processFailed(result.stderr)
            }
        }

        let deadline = ContinuousClock.now + .seconds(30)
        var lastError: Error?
        while ContinuousClock.now < deadline {
            do {
                let health = try await apiClient.health()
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

    static func versionOutputMatches(_ output: String) -> Bool {
        output
            .split(whereSeparator: {
                $0.isWhitespace || $0 == "(" || $0 == ")"
            })
            .contains { String($0) == requiredMetadata.version }
    }

    static func standardExecutableCandidates(
        homeDirectory: URL,
        environment: [String: String]
    ) -> [URL] {
        var paths: [String] = []
        if let explicit = environment["WXCLI_BINARY_PATH"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !explicit.isEmpty {
            paths.append((explicit as NSString).expandingTildeInPath)
        }
        paths.append(homeDirectory.appendingPathComponent(".local/bin/wx-cli").path)
        paths.append(contentsOf: [
            "/opt/homebrew/bin/wx-cli",
            "/usr/local/bin/wx-cli",
            homeDirectory.appendingPathComponent(".cargo/bin/wx-cli").path,
        ])
        if let searchPath = environment["PATH"] {
            paths.append(contentsOf: searchPath.split(separator: ":").compactMap { directory in
                let path = (String(directory) as NSString).expandingTildeInPath
                guard path.hasPrefix("/") else { return nil }
                return URL(fileURLWithPath: path)
                    .appendingPathComponent("wx-cli")
                    .path
            })
        }

        var seen: Set<String> = []
        return paths.compactMap { path in
            guard path.hasPrefix("/"), seen.insert(path).inserted else { return nil }
            return URL(fileURLWithPath: path).standardizedFileURL
        }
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
