import SwiftUI

@main
struct WeChatAssistantGUIApp: App {
    @StateObject private var model = AppViewModel()

    var body: some Scene {
        Window("微信助手", id: "main") {
            RootView(model: model)
                .frame(minWidth: 900, minHeight: 620)
        }
        .defaultSize(width: 1_120, height: 760)
        .commands {
            CommandGroup(after: .newItem) {
                Button("刷新消息") {
                    Task { await model.refresh() }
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
            Label("微信助手", systemImage: menuIcon)
                .accessibilityLabel("微信助手，\(model.connectionState.title)")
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
