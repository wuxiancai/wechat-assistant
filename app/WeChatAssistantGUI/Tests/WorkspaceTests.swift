import AppKit
import XCTest
@testable import WeChatAssistantGUI

final class WorkspaceTests: XCTestCase {
    @MainActor
    func testOneAccountHasIndependentBuyerAndSellerSearchesWithIdenticalDefaults() async throws {
        let suite = "workspace-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let runtime = fixtureRuntime(number: 1, defaults: defaults)
        let buyer = MessagePaneModel(runtime: runtime, role: .buyer)
        let seller = MessagePaneModel(runtime: runtime, role: .seller)

        XCTAssertEqual(buyer.filter, seller.filter)
        XCTAssertEqual(buyer.searchCriteria, seller.searchCriteria)
        buyer.filter.scope = .group
        buyer.updateSearchText("求购")
        seller.updateSearchText("出售")
        await buyer.submitSearch()
        await seller.submitSearch()

        XCTAssertEqual(buyer.displayedMessages.map(\.snippet), ["9101-求购-测试"])
        XCTAssertEqual(seller.displayedMessages.map(\.snippet), ["9101-出售-测试"])
        XCTAssertEqual(seller.filter.scope, .all)
        buyer.select(try XCTUnwrap(buyer.displayedMessages.first))
        XCTAssertTrue(buyer.showInspector)
        XCTAssertFalse(seller.showInspector)
        buyer.resetFilters()
        XCTAssertEqual(seller.displayedMessages.map(\.snippet), ["9101-出售-测试"])
    }

    @MainActor
    func testSearchNeverUsesAnotherAccountsService() async throws {
        let suite = "workspace-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = MessagePaneModel(runtime: fixtureRuntime(number: 1, defaults: defaults), role: .buyer)
        let second = MessagePaneModel(runtime: fixtureRuntime(number: 2, defaults: defaults), role: .buyer)
        for pane in [first, second] {
            pane.updateSearchText("4090")
            await pane.submitSearch()
        }
        XCTAssertEqual(first.displayedMessages.map(\.snippet), ["9101-4090-测试"])
        XCTAssertEqual(second.displayedMessages.map(\.snippet), ["9102-4090-测试"])
    }

    @MainActor
    func testThreeAccountWindowsReuseAnExistingWindowAndKeepSourceSelection() throws {
        let coordinator = AccountWindowCoordinator()
        let first = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        first.isReleasedWhenClosed = false
        defer { first.close() }
        coordinator.register(first, accountID: "1")

        let second = coordinator.openAccount("2", from: first) { NSView() }
        let third = coordinator.openAccount("3", from: first) { NSView() }
        defer {
            third.close()
        }
        XCTAssertFalse(second === third)
        XCTAssertTrue(coordinator.openAccount("2", from: first) { XCTFail("duplicate window"); return NSView() } === second)
        XCTAssertTrue(coordinator.openAccount("1", from: second) { XCTFail("duplicate primary"); return NSView() } === first)
        second.close()
        XCTAssertFalse(coordinator.openAccount("2", from: first) { NSView() } === second)
        coordinator.existingWindow(for: "2")?.close()
    }

    @MainActor
    func testUncheckedSelectionSwitchesTheSourceOnly() {
        let coordinator = AccountWindowCoordinator()
        let source = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        source.isReleasedWhenClosed = false
        defer { source.close() }
        coordinator.register(source, accountID: "1")

        var selection = "1"
        coordinator.selectAccount("2", currentID: selection, inNewWindow: false, from: source) {
            selection = $0
        } content: {
            XCTFail("Unchecked selection must use the current window")
            return NSView()
        }
        XCTAssertEqual(selection, "2")
        XCTAssertTrue(coordinator.existingWindow(for: "2") === source)
        XCTAssertNil(coordinator.existingWindow(for: "1"))
    }

    @MainActor
    func testSavedAutomaticMatchingRulesAreScopedToAccountAndPane() throws {
        let suite = "workspace-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let legacy = MessageKeywordFilter(conditions: ["内存"])
        MessageKeywordFilterStore.save(legacy, defaults: defaults)
        let first = fixtureRuntime(number: 1, defaults: defaults)
        let second = fixtureRuntime(number: 2, defaults: defaults)
        let buyer = MessagePaneModel(runtime: first, role: .buyer)
        let seller = MessagePaneModel(runtime: first, role: .seller)
        XCTAssertEqual(buyer.filter.keywordFilter, legacy)
        XCTAssertEqual(seller.filter.keywordFilter, legacy)

        let custom = MessageKeywordFilter(conditions: ["求购 显卡"])
        buyer.filter.keywordFilter = custom
        XCTAssertEqual(seller.filter.keywordFilter, legacy)
        XCTAssertEqual(MessagePaneModel(runtime: first, role: .buyer).filter.keywordFilter, custom)
        XCTAssertEqual(MessagePaneModel(runtime: second, role: .buyer).filter.keywordFilter, legacy)
    }

    @MainActor
    private func fixtureRuntime(number: Int, defaults: UserDefaults) -> AccountRuntime {
        let id = String(number)
        let status = BackendAccountStatus(
            accountID: id, baseWxid: id, displayName: "测试账号\(id)",
            hasKey: true, hasDataKey: true, encKeyCount: 0, lastActivity: nil, isActive: true
        )
        let url = URL(string: "http://127.0.0.1:\(9100 + number)")!
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [WorkspaceSearchProtocol.self]
        return AccountRuntime(
            service: ManagedAccountService(account: status, baseURL: url, runtimeRoot: nil),
            apiClient: APIClient(baseURL: url, session: URLSession(configuration: configuration)),
            filterDefaults: defaults
        )
    }
}

private final class WorkspaceSearchProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, url.path == "/api/v1/search",
              let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "q" })?.value,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let message = [
            "sort_seq": 1, "server_id": 100, "msg_type": 1, "sub_type": 0,
            "sender": "mock", "sender_display_name": "测试", "talker": "mock@chatroom",
            "talker_display_name": "模拟群", "create_time": 1, "status": 0,
            "direction": "incoming", "hit_type": "content", "snippet": "\(url.port ?? 0)-\(query)-测试",
        ] as [String: Any]
        let payload: [String: Any] = ["items": [message], "paging": [
            "limit": 500, "offset": 0, "returned": 1, "has_more": false, "total": 1,
        ]]
        do {
            let data = try JSONSerialization.data(withJSONObject: payload)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
