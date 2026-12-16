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
}
