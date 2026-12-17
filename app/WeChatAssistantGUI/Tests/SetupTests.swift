import AppKit
import XCTest
@testable import WeChatAssistantGUI

final class SetupTests: XCTestCase {
    func testThreeSetupStatesExist() {
        XCTAssertEqual(SetupCheckState.satisfied.rawValue, "satisfied")
        XCTAssertEqual(SetupCheckState.userActionRequired.rawValue, "userActionRequired")
        XCTAssertEqual(SetupCheckState.failed.rawValue, "failed")
    }

    func testSIPGuideContainsRecoveryCommand() {
        let check = SetupCheck(
            id: .sip,
            state: .userActionRequired,
            summary: "SIP 当前已启用",
            why: "需要关闭 SIP",
            risk: "系统保护降低",
            steps: ["进入 macOS Recovery"],
            command: "csrutil disable"
        )
        XCTAssertEqual(check.command, "csrutil disable")
        XCTAssertEqual(check.id.title, "SIP")
    }

    func testBackendFallbackPinsCurrentVersion() {
        let metadata = BackendManager.metadataFallback
        XCTAssertEqual(metadata.version, "0.7.4")
        XCTAssertEqual(metadata.commit.count, 40)
        XCTAssertEqual(metadata.serverURL, "http://127.0.0.1:9100")
    }

    func testBackendFallbackHashMatchesRepositoryPin() throws {
        let versionURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("backend/version.json")
        let metadata = try JSONDecoder().decode(
            BackendMetadata.self,
            from: Data(contentsOf: versionURL)
        )
        XCTAssertEqual(BackendManager.metadataFallback.binarySHA256, metadata.binarySHA256)
    }

    func testBackendVersionSignatureNormalization() {
        XCTAssertEqual(
            BackendManager.normalizedVersionSignature(
                "wx-cli 0.7.4 (6da4a37 2026-12-17)\n"
            ),
            "0.7.4 (6da4a37 2026-12-17)"
        )
        XCTAssertEqual(
            BackendManager.normalizedVersionSignature(
                "0.7.4 (6da4a37 2026-12-16)"
            ),
            "0.7.4 (6da4a37 2026-12-16)"
        )
    }

    func testAutomaticKeyExtractionUsesBundledCLI() {
        XCTAssertEqual(
            BackendManager.extractKeyArguments(timeoutSeconds: 120),
            ["key", "extract", "--timeout", "120"]
        )
    }

    func testWeChatLoginUsesSingleOpenLoginAction() {
        let check = SetupCoordinator.wechatLoginCheck(
            account: nil,
            accessibleCount: 0,
            activeCount: 1,
            processCount: 1,
            missingActiveCount: 1,
            totalCount: 1
        )
        let steps = check.steps.joined(separator: "\n")
        XCTAssertTrue(steps.contains("打开微信登录"))
        XCTAssertFalse(steps.contains("自动提取密钥"))
        XCTAssertNil(check.command)
    }

    func testPrivilegedAuthorizationCommandsUseFixedAbsolutePaths() {
        XCTAssertEqual(
            SetupCoordinator.privilegedCommand(for: .developerTools),
            "/usr/bin/sudo /usr/sbin/DevToolsSecurity -enable"
        )
        XCTAssertEqual(
            SetupCoordinator.privilegedCommand(for: .developerGroup),
            "/usr/bin/sudo /usr/bin/dscl . -append /Groups/_developer GroupMembership \"$(/usr/bin/id -un)\""
        )
        XCTAssertNil(SetupCoordinator.privilegedCommand(for: .lldb))
        XCTAssertNil(SetupCoordinator.privilegedCommand(for: .sip))
    }

    func testAuthorizationScriptExecutesCommandWithoutClipboard() {
        let command = "/usr/bin/sudo /usr/sbin/DevToolsSecurity -enable"
        let script = SetupCoordinator.authorizationScript(
            command: command,
            completionMessage: "完成"
        )
        XCTAssertTrue(script.hasPrefix("#!/bin/zsh"))
        XCTAssertTrue(script.contains(command))
        XCTAssertTrue(script.contains("exit \"$status\""))
        XCTAssertFalse(script.contains("pbcopy"))
        XCTAssertFalse(script.contains("pbpaste"))
    }

    @MainActor
    func testClosingLastWindowTerminatesApp() {
        let delegate = AppDelegate()
        XCTAssertTrue(
            delegate.applicationShouldTerminateAfterLastWindowClosed(NSApplication.shared)
        )
    }

    func testKeyScanTargetsOnlyActiveAccountsWhenActivityIsKnown() {
        let now: Int64 = 1_800_000_000
        let active = makeAccount(
            id: "active",
            hasKey: true,
            isActive: true,
            lastActivity: now
        )
        let inactiveRecent = makeAccount(
            id: "inactive",
            hasKey: false,
            isActive: false,
            lastActivity: now - 3_600
        )
        let knownActivity = BackendStatusResponse(
            wechatRunning: true,
            wechatPIDs: [101, 202],
            wechatVersion: "4.2.1",
            accounts: [active, inactiveRecent]
        )
        XCTAssertTrue(
            BackendManager.accountsNeedingKeyScan(
                in: knownActivity,
                now: now
            ).isEmpty
        )

        let activeWithoutKey = makeAccount(
            id: "active-missing",
            hasKey: false,
            isActive: true,
            lastActivity: now
        )
        let missingKey = BackendStatusResponse(
            wechatRunning: true,
            wechatPIDs: [101, 202],
            wechatVersion: "4.2.1",
            accounts: [activeWithoutKey, inactiveRecent]
        )
        XCTAssertEqual(
            BackendManager.accountsNeedingKeyScan(
                in: missingKey,
                now: now
            ).map(\.accountID),
            ["active-missing"]
        )

        let fallback = BackendStatusResponse(
            wechatRunning: true,
            wechatPIDs: [101],
            wechatVersion: "4.2.1",
            accounts: [inactiveRecent]
        )
        XCTAssertEqual(
            BackendManager.accountsNeedingKeyScan(
                in: fallback,
                now: now
            ).map(\.accountID),
            ["inactive"]
        )
    }

    private func makeAccount(
        id: String,
        hasKey: Bool,
        isActive: Bool,
        lastActivity: Int64
    ) -> BackendAccountStatus {
        BackendAccountStatus(
            accountID: id,
            baseWxid: id,
            displayName: id,
            hasKey: hasKey,
            hasDataKey: hasKey,
            encKeyCount: 0,
            lastActivity: lastActivity,
            isActive: isActive
        )
    }
}
