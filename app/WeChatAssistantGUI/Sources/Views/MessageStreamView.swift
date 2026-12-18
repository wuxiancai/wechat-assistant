import AppKit
import SwiftUI

struct MessageStreamView: View {
    @ObservedObject var model: MessagePaneModel
    private static let topID = "message-list-top"

    var body: some View {
        let messages = model.displayedMessages
        let query = model.displayedSearchQuery
        let isSearching = !query.isEmpty
        let isKeywordFiltering = model.activeMessageKeywordCount > 0
        Group {
            if messages.isEmpty {
                ContentUnavailableView(
                    emptyTitle(isSearching: isSearching, isKeywordFiltering: isKeywordFiltering),
                    systemImage: isSearching
                        ? "magnifyingglass"
                        : isKeywordFiltering ? "text.magnifyingglass" : "tray",
                    description: Text(
                        emptyDescription(
                            isSearching: isSearching,
                            isKeywordFiltering: isKeywordFiltering
                        )
                    )
                )
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            Color.clear
                                .frame(height: 0)
                                .accessibilityHidden(true)
                                .id(Self.topID)
                            ForEach(messages) { message in
                                MessageRowView(
                                    message: message,
                                    selected: model.selectedMessage?.id == message.id,
                                    searchQuery: query,
                                    onSelect: {
                                        model.select(message)
                                    }
                                )
                                .id(message.id)
                                Divider()
                                    .padding(.leading, 52)
                            }
                        }
                    }
                    .onChange(of: query) {
                        proxy.scrollTo(Self.topID, anchor: .top)
                    }
                    .onChange(of: model.isRemoteSearchActive) {
                        proxy.scrollTo(Self.topID, anchor: .top)
                    }
                    .onChange(of: model.filter.keywordFilter) {
                        proxy.scrollTo(Self.topID, anchor: .top)
                    }
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func emptyTitle(isSearching: Bool, isKeywordFiltering: Bool) -> String {
        if isSearching { return "没有搜索结果" }
        if isKeywordFiltering { return "暂无匹配消息" }
        return "暂无消息"
    }

    private func emptyDescription(isSearching: Bool, isKeywordFiltering: Bool) -> String {
        if isSearching { return "尝试缩短关键词；多个条件可用逗号分隔并要求同时满足。" }
        if isKeywordFiltering { return "调整关键词，或切换 AND 与 OR 条件关系。" }
        return "收到的新消息会实时显示在这里。"
    }
}

struct MessageRowView: View {
    let message: TimelineMessage
    let selected: Bool
    let searchQuery: String
    let onSelect: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Button(action: onSelect) {
                avatar
            }
            .buttonStyle(.plain)
            .help("查看消息详情")
            .accessibilityLabel("查看消息详情")

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    if message.isGroup {
                        CopyNameButton(
                            title: message.talkerDisplayName,
                            copyValue: cleanTalkerName,
                            help: "点击复制群名"
                        )
                        Text("·")
                            .foregroundStyle(.secondary)
                        if message.direction == .outgoing {
                            Text("我")
                                .font(.callout.weight(.semibold))
                                .lineLimit(1)
                        } else {
                            CopyNameButton(
                                title: message.senderDisplayName,
                                copyValue: cleanSenderName,
                                help: "点击复制发送者名称"
                            )
                        }
                    } else {
                        CopyNameButton(
                            title: message.talkerDisplayName,
                            copyValue: cleanTalkerName,
                            help: "点击复制私聊名称"
                        )
                        Text("·")
                            .foregroundStyle(.secondary)
                        Text(directionTitle)
                            .font(.callout.weight(.semibold))
                            .lineLimit(1)
                    }
                    Button(action: onSelect) {
                        Image(systemName: message.systemImage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("查看消息详情")
                    .accessibilityLabel("查看消息详情")
                    Spacer()
                    Text(formattedTime)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                SelectableMessageText(
                    text: message.snippet,
                    highlightQuery: searchQuery
                )
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(rowBackground)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(searchQuery.isEmpty ? "" : "搜索匹配，")\(headerTitle)，\(message.readableType)，\(formattedTime)，\(message.snippet)"
        )
    }

    private var rowBackground: Color {
        if selected { return .accentColor.opacity(0.12) }
        return searchQuery.isEmpty ? .clear : .yellow.opacity(0.16)
    }

    private var avatar: some View {
        ZStack {
            Circle()
                .fill(message.isGroup ? Color.orange.opacity(0.16) : Color.blue.opacity(0.14))
            Image(systemName: message.isGroup ? "person.3.fill" : "person.fill")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(message.isGroup ? .orange : .blue)
        }
        .frame(width: 30, height: 30)
    }

    private var cleanTalkerName: String {
        MessagePresentation.cleanDisplayName(message.talkerDisplayName)
    }

    private var cleanSenderName: String {
        MessagePresentation.cleanDisplayName(message.senderDisplayName)
    }

    private var directionTitle: String {
        switch message.direction {
        case .incoming: "收到"
        case .outgoing: "发出"
        case .unknown: "会话"
        }
    }

    private var headerTitle: String {
        if message.isGroup {
            let sender = message.direction == .outgoing ? "我" : message.senderDisplayName
            return "\(message.talkerDisplayName) · \(sender)"
        }
        return "\(message.talkerDisplayName) · \(directionTitle)"
    }

    private var formattedTime: String {
        Date(timeIntervalSince1970: TimeInterval(message.createTime))
            .formatted(date: .abbreviated, time: .shortened)
    }
}

struct SelectableMessageText: NSViewRepresentable {
    let text: String
    let highlightQuery: String

    func makeCoordinator() -> MessageTextSelectionCoordinator {
        MessageTextSelectionCoordinator()
    }

    func makeNSView(context: Context) -> NSTextView {
        let textView = NSTextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.drawsBackground = false
        textView.backgroundColor = .clear
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = .zero
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.delegate = context.coordinator
        textView.setAccessibilityLabel("消息正文")
        return textView
    }

    func updateNSView(_ textView: NSTextView, context: Context) {
        let coordinator = context.coordinator
        guard coordinator.lastText != text || coordinator.lastQuery != highlightQuery else {
            return
        }
        coordinator.lastText = text
        coordinator.lastQuery = highlightQuery
        textView.textStorage?.setAttributedString(attributedText)
        textView.setSelectedRange(NSRange(location: 0, length: 0))
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsView textView: NSTextView,
        context: Context
    ) -> CGSize? {
        guard let width = proposal.width,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer else {
            return nil
        }
        textView.frame.size.width = width
        textContainer.containerSize = NSSize(
            width: width,
            height: CGFloat.greatestFiniteMagnitude
        )
        layoutManager.ensureLayout(for: textContainer)
        let height = ceil(layoutManager.usedRect(for: textContainer).height)
        textView.frame.size.height = height
        return CGSize(width: width, height: max(18, height))
    }

    private var attributedText: NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.lineSpacing = 2
        let result = NSMutableAttributedString(
            string: text,
            attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.systemFontSize),
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: paragraph,
            ]
        )
        for range in MessagePresentation.matchRanges(in: text, query: highlightQuery) {
            result.addAttribute(
                .backgroundColor,
                value: NSColor.systemYellow.withAlphaComponent(0.45),
                range: NSRange(range, in: text)
            )
        }
        return result
    }
}

@MainActor
final class MessageTextSelectionCoordinator: NSObject, NSTextViewDelegate {
    var copyHandler: (String) -> Void = { text in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    var lastText: String?
    var lastQuery: String?
    private var copyTask: Task<Void, Never>?

    func textViewDidChangeSelection(_ notification: Notification) {
        guard let textView = notification.object as? NSTextView else { return }
        let selectedRange = textView.selectedRange()
        copyTask?.cancel()
        guard selectedRange.length > 0 else { return }
        let selected = (textView.string as NSString).substring(with: selectedRange)
        copyTask = Task { [weak self, weak textView] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled,
                  let self,
                  let textView,
                  textView.selectedRange() == selectedRange else {
                return
            }
            self.copyHandler(selected)
        }
    }
}

private struct CopyNameButton: View {
    let title: String
    let copyValue: String
    let help: String
    @State private var isHovering = false
    @State private var didCopy = false

    var body: some View {
        Button(action: copy) {
            Text(title)
                .font(.callout.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(isHovering ? Color.accentColor : Color.primary)
                .padding(.horizontal, 3)
                .padding(.vertical, 1)
                .background(
                    backgroundColor,
                    in: RoundedRectangle(cornerRadius: 4)
                )
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { isHovering = $0 }
        .accessibilityLabel("\(help)，\(copyValue)")
    }

    private var backgroundColor: Color {
        if didCopy { return .green.opacity(0.18) }
        if isHovering { return .accentColor.opacity(0.10) }
        return .clear
    }

    private func copy() {
        let value = copyValue.isEmpty ? title : copyValue
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        didCopy = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(700))
            didCopy = false
        }
    }
}
