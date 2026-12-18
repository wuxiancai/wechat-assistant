import AppKit
import SwiftUI

struct RootView: View {
    @ObservedObject var model: AppViewModel
    let windows: AccountWindowCoordinator
    private let isMainWindow: Bool
    private let showMain: (() -> Void)?
    @Environment(\.openWindow) private var openWindow
    @State private var anchor = AccountWindowAnchor()
    @State private var accountID: String?
    @State private var openInNewWindow: Bool

    init(
        model: AppViewModel, windows: AccountWindowCoordinator, accountID: String? = nil,
        showMain: (() -> Void)? = nil
    ) {
        self.model = model
        self.windows = windows
        self.isMainWindow = accountID == nil
        self.showMain = showMain
        _accountID = State(initialValue: accountID)
        _openInNewWindow = State(initialValue: accountID != nil)
    }

    private var selectedAccountID: String? {
        isMainWindow ? model.selectedAccountID : accountID
    }

    private var selectedSlot: AccountSlot? {
        model.slots.first { $0.id == selectedAccountID }
    }

    var body: some View {
        MainWindowView(
            model: model,
            selectedSlot: selectedSlot,
            pinnedAccountMissing: !isMainWindow && selectedSlot == nil,
            openInNewWindow: $openInNewWindow,
            selectAccount: selectAccount,
            openSetup: openSetup
        )
        .frame(minWidth: 950, minHeight: 620)
        .background {
            AccountWindowRegistration(
                coordinator: windows,
                anchor: anchor,
                accountID: selectedAccountID,
                title: selectedSlot.map { "微信助手 · \($0.title)" } ?? "微信助手"
            )
        }
        .task {
            if isMainWindow { await model.start() }
        }
        .sheet(isPresented: Binding(
            get: { isMainWindow && model.showSetup },
            set: { if isMainWindow { model.showSetup = $0 } }
        )) {
            SetupWizardView(model: model, setup: model.setup)
        }
        .alert(
            "操作失败",
            isPresented: Binding(
                get: { isMainWindow && model.errorMessage != nil },
                set: { if isMainWindow && !$0 { model.errorMessage = nil } }
            )
        ) {
            Button("好") { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private func selectAccount(_ id: String) {
        guard model.slots.contains(where: { $0.id == id }) else { return }
        let showMain = showMain ?? { openWindow(id: "main") }
        windows.selectAccount(
            id, currentID: selectedAccountID, inNewWindow: openInNewWindow, from: anchor.window
        ) { target in
            if isMainWindow { model.selectAccount(target) }
            else { accountID = target }
        } content: {
            NSHostingView(rootView: RootView(
                model: model, windows: windows, accountID: id, showMain: showMain
            ))
        }
    }

    private func openSetup() {
        if !isMainWindow {
            showMain?()
            NSApp.activate(ignoringOtherApps: true)
        }
        model.openSetup()
    }
}

struct NotReadyView: View {
    @ObservedObject var setup: SetupCoordinator
    let openSetup: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "exclamationmark.bubble")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.secondary)
            Text("微信助手尚未就绪")
                .font(.title3.weight(.semibold))
            Text("请完成运行条件检查。条件未满足时不会显示消息。")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let first = setup.firstBlockingCheck {
                Text("待处理：\(first.id.title)")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
            Button("查看运行条件") {
                openSetup()
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }
}
