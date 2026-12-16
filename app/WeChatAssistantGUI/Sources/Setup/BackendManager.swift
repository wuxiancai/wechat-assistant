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
    static let metadataFallback = BackendMetadata(
        name: "wx-cli",
        version: "0.7.4",
        commit: "6da4a37873186155ca1f20aeffbb3a54ff9e157c",
        builtAt: "2026-12-16",
        source: "https://github.com/pandorafuture/wx-cli",
        binarySHA256: "44cfeba0f2a752b16b2dbf85ff681130759e1707e595ff8fe49475218b4cd1b5",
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
        let metadata = try await validateAndPrepareBackend()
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
