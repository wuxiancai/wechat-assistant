import SwiftUI

struct MainWindowView: View {
    @ObservedObject var model: AppViewModel
    let selectedSlot: AccountSlot?
    let pinnedAccountMissing: Bool
    @Binding var openInNewWindow: Bool
    let selectAccount: (String) -> Void
    let openSetup: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if model.isCheckingSetup {
                Spacer()
                ProgressView("正在检查微信账号…")
                Spacer()
            } else if let runtime = selectedSlot?.runtime {
                AccountWorkspaceView(runtime: runtime)
                    .id(ObjectIdentifier(runtime))
            } else if let selectedSlot {
                UnavailableAccountView(slot: selectedSlot) {
                    Task { await model.recheckSetup() }
                }
            } else if pinnedAccountMissing {
                ContentUnavailableView(
                    "没有找到此窗口的账号",
                    systemImage: "person.crop.circle.badge.questionmark",
                    description: Text("可在上方选择其他账号，或重新检查运行条件。")
                )
            } else {
                NotReadyView(setup: model.setup, openSetup: openSetup)
            }
        }
        .background(.background)
    }

    private var header: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("微信助手").font(.headline)
                Text(accountSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(accountSummary)
            }

            accountMenu
            Toggle("在新窗口打开", isOn: $openInNewWindow)
                .toggleStyle(.checkbox)
                .fixedSize()
                .help("勾选后选择其他账号，在独立窗口打开；当前窗口不切换。")

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 3) {
                ConnectionStatusView(state: connectionState)
                Text("最近成功同步：\(selectedSlot?.runtime?.lastSyncText ?? "尚未同步")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .fixedSize()

            Button {
                if let runtime = selectedSlot?.runtime {
                    Task { await runtime.refresh() }
                }
            } label: {
                Label("刷新当前账号", systemImage: "arrow.clockwise")
                    .labelStyle(.iconOnly)
            }
            .help("刷新当前账号消息")
            .disabled(selectedSlot?.runtime == nil || selectedSlot?.runtime?.isRefreshing == true)

            Button(action: openSetup) {
                Label("运行条件", systemImage: "checkmark.shield")
                    .labelStyle(.iconOnly)
            }
            .help("运行条件与设置")
        }
        .padding(.horizontal, 16)
        .frame(height: 58)
    }

    private var accountMenu: some View {
        Menu {
            ForEach(model.slots) { slot in
                Button {
                    selectAccount(slot.id)
                } label: {
                    Label(accountMenuTitle(slot), systemImage: slot.id == selectedSlot?.id
                        ? "checkmark" : (slot.runtime == nil ? "key.slash" : "person.crop.circle"))
                }
            }
        } label: {
            Label(selectedSlot?.title ?? "选择账号", systemImage: "person.crop.circle")
                .lineLimit(1)
        }
        .accessibilityLabel("微信账号：\(selectedSlot?.title ?? "选择账号")")
        .help("选择要查看的微信账号")
        .frame(width: 190)
        .disabled(model.isCheckingSetup || model.slots.isEmpty)
    }

    private func accountMenuTitle(_ slot: AccountSlot) -> String {
        if slot.runtime == nil { return "\(slot.title)（不可读）" }
        if let runtime = slot.runtime, runtime.unreadCount > 0 {
            return "\(slot.title)（\(runtime.unreadCount) 条未读）"
        }
        return slot.title
    }

    private var accountSummary: String {
        guard !model.slots.isEmpty else { return "未识别账号" }
        let processText = model.wechatProcessCount > 0 ? "\(model.wechatProcessCount) 个微信进程 · " : ""
        return "\(processText)\(model.activeDiscoveredAccountCount) 个活跃 / \(model.slots.count) 个账号，\(model.readableAccountCount) 个可读"
    }

    private var connectionState: ConnectionState {
        if model.isCheckingSetup { return .checking }
        if let runtime = selectedSlot?.runtime { return runtime.connectionState }
        if let error = selectedSlot?.error { return .unavailable(error) }
        return .notReady
    }
}

private struct AccountWorkspaceView: View {
    @ObservedObject var runtime: AccountRuntime

    var body: some View {
        HStack(spacing: 0) {
            AccountMessagePane(runtime: runtime, role: .buyer)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            AccountMessagePane(runtime: runtime, role: .seller)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .alert("同步失败", isPresented: Binding(
            get: { runtime.errorMessage != nil },
            set: { if !$0 { runtime.errorMessage = nil } }
        )) {
            Button("好") { runtime.errorMessage = nil }
        } message: {
            Text(runtime.errorMessage ?? "")
        }
    }
}

private struct AccountMessagePane: View {
    @StateObject private var model: MessagePaneModel

    init(runtime: AccountRuntime, role: MessagePaneRole) {
        _model = StateObject(wrappedValue: MessagePaneModel(runtime: runtime, role: role))
    }

    var body: some View {
        VStack(spacing: 0) {
            FilterBarView(model: model)
            Divider()
            MessageStreamView(model: model)
        }
        .accessibilityIdentifier("message-pane-\(model.role.rawValue)")
        .sheet(isPresented: $model.showInspector) {
            if let message = model.selectedMessage {
                MessageInspectorView(message: message) { model.showInspector = false }
                    .frame(minWidth: 420, minHeight: 350)
            }
        }
        .alert("操作失败", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button("好") { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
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
