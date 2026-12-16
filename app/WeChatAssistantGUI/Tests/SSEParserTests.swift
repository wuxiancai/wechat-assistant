import XCTest
@testable import WeChatAssistantGUI

final class SSEParserTests: XCTestCase {
    func testMessageHeartbeatAndSession() {
        var parser = SSEParser()
        XCTAssertNil(parser.consume(line: "event: message"))
        XCTAssertNil(
            parser.consume(
                line: """
                data: {"talker":"wxid_friend","talker_display_name":"好友","messages":[{"sort_seq":1,"server_id":2,"msg_type":1,"sub_type":0,"sender":"wxid_friend","sender_display_name":"好友","talker":"wxid_friend","talker_display_name":"好友","create_time":1800000000,"status":0,"direction":"incoming","snippet":"你好"}],"anchor_sort_seq":1}
                """
            )
        )
        guard case .message(let payload)? = parser.consume(line: "") else {
            return XCTFail("message event not decoded")
        }
        XCTAssertEqual(payload.messages.first?.snippet, "你好")

        XCTAssertNil(parser.consume(line: "event: heartbeat"))
        XCTAssertNil(parser.consume(line: "data: {\"type\":\"heartbeat\"}"))
        guard case .heartbeat? = parser.consume(line: "") else {
            return XCTFail("heartbeat event not decoded")
        }

        XCTAssertNil(parser.consume(line: "event: session"))
        XCTAssertNil(parser.consume(line: "data: {\"display_name\":\"好友\",\"detected_at\":2,\"last_sort_seq\":3}"))
        guard case .session(let session)? = parser.consume(line: "") else {
            return XCTFail("session event not decoded")
        }
        XCTAssertEqual(session.displayName, "好友")
    }

    func testReconnectBackoffIsBounded() {
        XCTAssertEqual(
            (0...8).map(ReconnectPolicy.delay(forAttempt:)),
            [1, 2, 4, 8, 16, 30, 30, 30, 30]
        )
    }

    func testSuccessfulResponseEmitsConnectedSignal() throws {
        guard case .connected = try SSEClient.connectionEvent(statusCode: 200) else {
            return XCTFail("SSE 200 response must confirm the connection")
        }
        XCTAssertThrowsError(try SSEClient.connectionEvent(statusCode: 503))
    }
}
