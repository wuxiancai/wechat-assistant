import AppKit
import SwiftUI

struct SetupWizardView: View {
    @ObservedObject var model: AppViewModel
    @ObservedObject var setup: SetupCoordinator
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HSplitView {
                checkList
                    .frame(minWidth: 250, idealWidth: 280, maxWidth: 320)
                detail
                    .frame(minWidth: 430)
            }
        }
        .frame(minWidth: 760, minHeight: 540)
        .onAppear {
            setup.selectedCheckID = setup.selectedCheckID
                ?? setup.firstBlockingCheck?.id
                ?? setup.checks.first?.id
        }
        .sheet(isPresented: $setup.showBlocker) {
            if let check = setup.selectedCheck {
                SetupBlockerView(
                    check: check,
                    setup: setup,
                    model: model,
                    dismissWizard: { dismiss() }
                )
            }
        }
        .alert(
            "操作失败",
            isPresented: Binding(
                get: { setup.lastError != nil },
                set: { if !$0 { setup.lastError = nil } }
            )
        ) {
            Button("好") {
                setup.lastError = nil
            }
        } message: {
            Text(setup.lastError ?? "")
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("运行条件与首次设置")
                    .font(.title3.weight(.semibold))
                Text("\(setup.satisfiedCount)/\(SetupCheckID.allCases.count) 项已满足")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if setup.isChecking {
                ProgressView()
                    .controlSize(.small)
                Text("正在检测")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button("稍后处理") {
                dismiss()
            }
            Button("重新检测全部") {
                Task { await model.recheckSetup() }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(setup.isChecking || setup.isExtractingKey)
        }
        .padding(16)
    }

    private var checkList: some View {
        ScrollView {
            LazyVStack(spacing: 4) {
                ForEach(setup.checks) { check in
                    Button {
                        setup.selectedCheckID = check.id
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: icon(for: check.state))
                                .foregroundStyle(color(for: check.state))
                                .frame(width: 18)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(check.id.title)
                                    .font(.callout.weight(.medium))
                                Text(check.summary)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(
                            setup.selectedCheckID == check.id
                                ? Color.accentColor.opacity(0.12)
                                : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(8)
        }
        .background(.regularMaterial)
    }

    @ViewBuilder
    private var detail: some View {
        if let check = setup.selectedCheck {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Image(systemName: icon(for: check.state))
                            .font(.title2)
                            .foregroundStyle(color(for: check.state))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(check.id.title)
                                .font(.title3.weight(.semibold))
                            Text(check.summary)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if check.state != .satisfied {
                        infoBlock("为什么需要", check.why)
                        infoBlock("风险和影响", check.risk)
                        if !check.steps.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("操作步骤")
                                    .font(.headline)
                                ForEach(Array(check.steps.enumerated()), id: \.offset) { index, step in
                                    HStack(alignment: .top, spacing: 8) {
                                        Text("\(index + 1).")
                                            .font(.callout.monospacedDigit())
                                        Text(step)
                                    }
                                }
                            }
                        }
                        if let command = check.command {
                            commandBlock(command)
                        }
                        if check.id == .wechatLogin, setup.needsKeyExtraction {
                            extractionControls
                        }
                        if check.id == .lldb || check.id == .python {
                            Button("打开安装授权") {
                                setup.requestDeveloperToolsInstall()
                            }
                            .help("打开 macOS 的 Xcode Command Line Tools 安装授权弹窗")
                        }
                        if check.id == .developerTools || check.id == .developerGroup,
                           let command = check.command {
                            Button("复制命令并打开终端") {
                                setup.openTerminalWithCommand(command)
                            }
                            .help("命令已复制到剪贴板，请在终端中粘贴并按回车")
                        }
                        HStack {
                            if check.id == .sip {
                                Button("查看 Apple 官方说明") {
                                    setup.openSIPGuide()
                                }
                            }
                            if check.id == .wechatProcess
                                || (check.id == .wechatLogin && !setup.needsKeyExtraction) {
                                Button("打开微信") {
                                    setup.openWeChat()
                                }
                            }
                            Button("查看阻塞式解决步骤") {
                                setup.presentBlocker(for: check.id)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    } else {
                        Label("此检查项已满足", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            ContentUnavailableView(
                "选择一个检查项",
                systemImage: "checklist",
                description: Text("查看当前检测结果和操作步骤。")
            )
        }
    }

    private func infoBlock(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.headline)
            Text(body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var extractionControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                Task {
                    if await setup.extractKey() {
                        await model.recheckSetup()
                    }
                }
            } label: {
                Label(
                    setup.isExtractingKey ? "正在提取密钥…" : "自动提取密钥",
                    systemImage: "key.fill"
                )
            }
            .buttonStyle(.borderedProminent)
            .disabled(!setup.canExtractKey || setup.isExtractingKey)
            .help("自动运行内置 wx-cli 的 key extract，微信会短暂重启")

            if !setup.canExtractKey {
                Text("请先完成上面的系统条件，再点击自动提取。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if setup.isExtractingKey {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("微信会短暂重启，请在弹出的微信窗口中完成登录。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func commandBlock(_ command: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("可用命令")
                .font(.headline)
            HStack(alignment: .top) {
                Text(command)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                Spacer()
                Button {
                    setup.copyCommand(command)
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .help("复制命令")
            }
            .padding(10)
            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
        }
    }

    private func icon(for state: SetupCheckState) -> String {
        switch state {
        case .satisfied: "checkmark.circle.fill"
        case .userActionRequired: "exclamationmark.circle.fill"
        case .failed: "xmark.circle.fill"
        }
    }

    private func color(for state: SetupCheckState) -> Color {
        switch state {
        case .satisfied: .green
        case .userActionRequired: .orange
        case .failed: .red
        }
    }
}

struct SetupBlockerView: View {
    let check: SetupCheck
    @ObservedObject var setup: SetupCoordinator
    @ObservedObject var model: AppViewModel
    let dismissWizard: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title2)
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 3) {
                    Text(check.id.title)
                        .font(.title3.weight(.semibold))
                    Text(check.summary)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(18)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(check.why)
                    Text(check.risk)
                        .foregroundStyle(.secondary)
                    ForEach(Array(check.steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .top, spacing: 8) {
                            Text("\(index + 1).")
                                .font(.callout.monospacedDigit())
                            Text(step)
                        }
                    }
                    if let command = check.command {
                        HStack {
                            Text(command)
                                .font(.system(.body, design: .monospaced))
                                .textSelection(.enabled)
                            Spacer()
                            Button("复制") {
                                setup.copyCommand(command)
                            }
                        }
                        .padding(10)
                        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
                    }
                    if check.id == .wechatLogin, setup.needsKeyExtraction {
                        Button {
                            Task {
                                if await setup.extractKey() {
                                    await model.recheckSetup()
                                    if setup.completed {
                                        setup.showBlocker = false
                                        dismissWizard()
                                        dismiss()
                                    }
                                }
                            }
                        } label: {
                            Label(
                                setup.isExtractingKey ? "正在提取密钥…" : "自动提取密钥",
                                systemImage: "key.fill"
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!setup.canExtractKey || setup.isExtractingKey)
                        .help("自动运行内置 wx-cli 的 key extract，微信会短暂重启")
                        if setup.isExtractingKey {
                            HStack(spacing: 6) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("微信会短暂重启，请在弹出的微信窗口中完成登录。")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    if check.id == .lldb || check.id == .python {
                        Button("打开安装授权") {
                            setup.requestDeveloperToolsInstall()
                        }
                        .help("打开 macOS 的 Xcode Command Line Tools 安装授权弹窗")
                    }
                    if check.id == .developerTools || check.id == .developerGroup,
                       let command = check.command {
                        Button("复制命令并打开终端") {
                            setup.openTerminalWithCommand(command)
                        }
                        .help("命令已复制到剪贴板，请在终端中粘贴并按回车")
                    }
                    if check.id == .sip {
                        Button("查看 Apple 官方说明") {
                            setup.openSIPGuide()
                        }
                    }
                    if check.id == .wechatProcess
                        || (check.id == .wechatLogin && !setup.needsKeyExtraction) {
                        Button("打开微信") {
                            setup.openWeChat()
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("其他意见/问题")
                            .font(.headline)
                        TextEditor(text: $setup.otherFeedback)
                            .frame(height: 72)
                            .overlay {
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(.separator)
                            }
                    }
                }
                .padding(18)
            }
            Divider()
            HStack {
                Button("稍后处理") {
                    setup.showBlocker = false
                }
                Spacer()
                Button("重新检测") {
                    Task {
                        await model.recheckSetup()
                        if setup.completed {
                            setup.showBlocker = false
                            dismissWizard()
                            dismiss()
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(setup.isChecking || setup.isExtractingKey)
            }
            .padding(14)
        }
        .frame(width: 620, height: 560)
        .alert(
            "操作失败",
            isPresented: Binding(
                get: { setup.lastError != nil },
                set: { if !$0 { setup.lastError = nil } }
            )
        ) {
            Button("好") {
                setup.lastError = nil
            }
        } message: {
            Text(setup.lastError ?? "")
        }
    }
}
