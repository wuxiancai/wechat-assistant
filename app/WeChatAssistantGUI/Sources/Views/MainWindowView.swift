import SwiftUI

struct MainWindowView: View {
    @ObservedObject var model: AppViewModel

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if model.isCheckingSetup {
                Spacer()
                ProgressView("正在检查微信账号…")
                Spacer()
            } else if model.slots.isEmpty {
                NotReadyView(setup: model.setup) {
                    model.openSetup()
                }
            } else {
                HSplitView {
                    AccountSidebarView(model: model)
                        .frame(minWidth: 205, idealWidth: 230, maxWidth: 280)

                    if let runtime = model.selectedRuntime {
                        AccountWorkspaceView(runtime: runtime)
                            .frame(minWidth: 620)
                    } else if let slot = model.selectedSlot {
                        UnavailableAccountView(slot: slot) {
                            Task { await model.recheckSetup() }
                        }
                        .frame(minWidth: 620)
                    }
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
                .help("刷新当前账号消息")
                .disabled(model.selectedRuntime == nil || model.selectedRuntime?.isRefreshing == true)

                Button {
                    model.selectedRuntime?.showInspector.toggle()
                } label: {
                    Label("详情", systemImage: "sidebar.right")
                }
                .help("显示或隐藏消息详情")
                .disabled(
                    model.selectedRuntime == nil
                        || model.selectedRuntime?.selectedMessage == nil
                )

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
                Text(accountSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(accountSubtitle)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                ConnectionStatusView(state: model.connectionState)
                Text("最近成功同步：\(model.lastSyncText)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help("显示当前账号最近一次成功完成同步请求或收到新消息的时间，不是时钟。")
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 58)
    }

    private var accountSubtitle: String {
        let account = model.selectedSlot?.title ?? "未识别账号"
        guard !model.slots.isEmpty else { return account }
        let processText = model.wechatProcessCount > 0
            ? "\(model.wechatProcessCount) 个微信进程 · "
            : ""
        return "\(account) · \(processText)\(model.activeDiscoveredAccountCount) 个活跃 / \(model.slots.count) 个账号，\(model.readableAccountCount) 个可读"
    }
}

struct AccountSidebarView: View {
    @ObservedObject var model: AppViewModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("账号")
                    .font(.headline)
                Spacer()
                Text("\(model.readableAccountCount)/\(model.slots.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .frame(height: 38)

            Divider()

            List(selection: $model.selectedAccountID) {
                ForEach(model.slots) { slot in
                    AccountSidebarRow(slot: slot)
                        .tag(slot.id)
                        .listRowInsets(
                            EdgeInsets(top: 7, leading: 8, bottom: 7, trailing: 8)
                        )
                }
            }
            .listStyle(.sidebar)
        }
        .background(.regularMaterial)
    }
}

private struct AccountSidebarRow: View {
    let slot: AccountSlot

    var body: some View {
        if let runtime = slot.runtime {
            AccountRuntimeSidebarRow(slot: slot, runtime: runtime)
        } else {
            HStack(spacing: 9) {
                Image(systemName: "key.slash")
                    .foregroundStyle(.orange)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(slot.title)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                    Text(slot.error ?? "不可读取")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }
            .contentShape(Rectangle())
            .accessibilityLabel("\(slot.title)，\(slot.account.isActive ? "活跃" : "未活跃")，不可读取")
        }
    }
}

private struct AccountRuntimeSidebarRow: View {
    let slot: AccountSlot
    @ObservedObject var runtime: AccountRuntime

    var body: some View {
        HStack(spacing: 9) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)

            VStack(alignment: .leading, spacing: 2) {
                Text(slot.title)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text(statusSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if runtime.unreadCount > 0 {
                Text("\(runtime.unreadCount)")
                    .font(.caption2.monospacedDigit())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
            }
        }
        .contentShape(Rectangle())
        .accessibilityLabel(
            "\(slot.title)，\(slot.account.isActive ? "活跃" : "未活跃")，\(runtime.connectionState.title)，\(runtime.unreadCount) 条未读"
        )
    }

    private var statusSubtitle: String {
        "\(runtime.connectionState.title) · \(slot.account.isActive ? "活跃" : "未活跃")"
    }

    private var statusColor: Color {
        switch runtime.connectionState {
        case .connected:
            .green
        case .connecting, .checking, .reconnecting:
            .orange
        case .notReady, .unavailable:
            .red
        }
    }
}

private struct AccountWorkspaceView: View {
    @ObservedObject var runtime: AccountRuntime

    var body: some View {
        VStack(spacing: 0) {
            FilterBarView(model: runtime)
            Divider()
            HSplitView {
                MessageStreamView(model: runtime)
                    .frame(minWidth: 440)
                if runtime.showInspector, let message = runtime.selectedMessage {
                    MessageInspectorView(message: message) {
                        runtime.showInspector = false
                    }
                        .frame(minWidth: 260, idealWidth: 300, maxWidth: 400)
                }
            }
        }
        .alert(
            "操作失败",
            isPresented: Binding(
                get: { runtime.errorMessage != nil },
                set: { if !$0 { runtime.errorMessage = nil } }
            )
        ) {
            Button("好") {
                runtime.errorMessage = nil
            }
        } message: {
            Text(runtime.errorMessage ?? "")
        }
    }
}

private struct UnavailableAccountView: View {
    let slot: AccountSlot
    let onRecheck: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "key.slash")
                .font(.system(size: 38, weight: .light))
                .foregroundStyle(.orange)
            Text(slot.title)
                .font(.title3.weight(.semibold))
            Text(
                slot.account.isActive
                    ? "该账号正在微信中运行，但当前无法读取消息。"
                    : "该账号当前未检测到活跃微信进程，且无法读取消息。"
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            Text(slot.error ?? "该账号当前不可读取")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("重新检测", action: onRecheck)
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }
}
