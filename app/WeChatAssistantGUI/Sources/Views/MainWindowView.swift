import SwiftUI

struct MainWindowView: View {
    @ObservedObject var model: AppViewModel

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if model.connectionState == .checking {
                Spacer()
                ProgressView("正在检查账号…")
                Spacer()
            } else if model.setup.completed, model.currentAccount != nil {
                FilterBarView(model: model)
                Divider()
                messageArea
            } else {
                NotReadyView(setup: model.setup) {
                    model.showSetup = true
                }
            }
        }
        .background(.background)
        .toolbar {
            ToolbarItemGroup {
                Button {
                    Task { await model.refresh() }
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .help("刷新消息")
                .disabled(model.currentAccount == nil || model.isRefreshing)

                Button {
                    model.showInspector.toggle()
                } label: {
                    Label("详情", systemImage: "sidebar.right")
                }
                .help("显示或隐藏消息详情")
                .disabled(model.selectedMessage == nil)

                Button {
                    model.openSetup()
                } label: {
                    Label("运行条件", systemImage: "checkmark.shield")
                }
                .help("运行条件与设置")
            }
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("微信助手")
                    .font(.headline)
                Text(model.currentAccount?.name ?? "未识别账号")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                ConnectionStatusView(state: model.connectionState)
                Text("最近成功同步：\(model.lastSyncText)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help("显示最近一次成功完成同步请求或收到新消息的时间，不是时钟。")
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 58)
    }

    private var messageArea: some View {
        HSplitView {
            MessageStreamView(model: model)
                .frame(minWidth: 480)
            if model.showInspector, let message = model.selectedMessage {
                MessageInspectorView(message: message)
                    .frame(minWidth: 280, idealWidth: 320, maxWidth: 420)
            }
        }
    }
}
