import SwiftUI

struct MenuBarContent: View {
    @ObservedObject var model: AppViewModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                ConnectionStatusView(state: model.connectionState)
                Spacer()
                if model.unreadCount > 0 {
                    Text("\(model.unreadCount)")
                        .font(.caption.monospacedDigit())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: Capsule())
                }
            }
            if let account = model.currentAccount {
                Text(account.name)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Divider()

            Button("显示主窗口") {
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
                model.markRead()
            }
            .keyboardShortcut("o")

            Button("刷新消息") {
                Task { await model.refresh() }
            }

            Button("运行条件与设置") {
                openWindow(id: "main")
                model.openSetup()
                NSApp.activate(ignoringOtherApps: true)
            }

            Divider()

            Button("退出微信助手") {
                NSApp.terminate(nil)
            }
            .keyboardShortcut("q")
        }
        .padding(10)
        .frame(width: 260)
    }
}
