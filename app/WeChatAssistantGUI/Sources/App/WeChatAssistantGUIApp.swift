import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(
        _ sender: NSApplication
    ) -> Bool {
        true
    }
}

@main
struct WeChatAssistantGUIApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppViewModel()
    @StateObject private var windows = AccountWindowCoordinator()

    var body: some Scene {
        Window("微信助手", id: "main") {
            RootView(model: model, windows: windows)
        }
        .defaultSize(width: 1_120, height: 760)
        .commands {
            CommandGroup(after: .newItem) {
                Button("刷新消息") {
                    Task { await model.refreshAll() }
                }
                .keyboardShortcut("r", modifiers: .command)

                Button("检查运行条件") {
                    model.openSetup()
                }
                .keyboardShortcut(",", modifiers: [.command, .shift])
            }
        }

        MenuBarExtra {
            MenuBarContent(model: model)
        } label: {
            HStack(spacing: 3) {
                Image(systemName: menuIcon)
                if model.unreadCount > 0 {
                    Text("\(model.unreadCount)")
                        .font(.caption2.monospacedDigit())
                }
            }
            .accessibilityLabel(
                model.unreadCount > 0
                    ? "微信助手，\(model.connectionState.title)，\(model.unreadCount) 条新消息"
                    : "微信助手，\(model.connectionState.title)"
            )
        }
    }

    private var menuIcon: String {
        switch model.connectionState {
        case .connected:
            "bubble.left.and.bubble.right.fill"
        case .connecting, .checking, .reconnecting:
            "arrow.trianglehead.2.clockwise.rotate.90"
        case .notReady, .unavailable:
            "exclamationmark.bubble"
        }
    }
}
