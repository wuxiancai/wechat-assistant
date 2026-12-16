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

    func testBackendRequirementPinsCurrentVersion() {
        let metadata = BackendManager.requiredMetadata
        XCTAssertEqual(metadata.version, "0.7.4")
        XCTAssertEqual(metadata.commit.count, 40)
        XCTAssertEqual(metadata.serverURL, "http://127.0.0.1:9100")
    }

    func testBackendVersionOutputRecognition() {
        XCTAssertTrue(
            BackendManager.versionOutputMatches("wx-cli 0.7.4 (6da4a37 2026-12-16)")
        )
        XCTAssertFalse(
            BackendManager.versionOutputMatches("wx-cli 0.7.3 (6da4a37 2026-12-16)")
        )
    }

    func testBackendCandidatesPreferExplicitInstallation() {
        let home = URL(fileURLWithPath: "/Users/example")
        let candidates = BackendManager.standardExecutableCandidates(
            homeDirectory: home,
            environment: [
                "WXCLI_BINARY_PATH": "/custom/bin/wx-cli",
                "PATH": "/usr/bin:/opt/homebrew/bin",
            ]
        )
        XCTAssertEqual(candidates.first?.path, "/custom/bin/wx-cli")
        XCTAssertTrue(candidates.contains { $0.path == "/Users/example/.local/bin/wx-cli" })
        XCTAssertTrue(candidates.contains { $0.path == "/opt/homebrew/bin/wx-cli" })
    }
}
