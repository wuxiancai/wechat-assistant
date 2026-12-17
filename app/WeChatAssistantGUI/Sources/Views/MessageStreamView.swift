import SwiftUI

struct MessageStreamView: View {
    @ObservedObject var model: AccountRuntime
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
                                    searchQuery: query
                                )
                                .id(message.id)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    model.select(message)
                                }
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

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            avatar
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(highlighted(headerTitle))
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                    Image(systemName: message.systemImage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .help(message.readableType)
                    Spacer()
                    Text(formattedTime)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Text(highlighted(message.snippet))
                    .font(.body)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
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

    private func highlighted(_ text: String) -> AttributedString {
        var result = AttributedString(text)
        for match in MessagePresentation.matchRanges(in: text, query: searchQuery) {
            if let range = Range(match, in: result) {
                result[range].backgroundColor = .yellow.opacity(0.55)
            }
        }
        return result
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

    private var headerTitle: String {
        if message.isGroup {
            let sender = message.direction == .outgoing ? "我" : message.senderDisplayName
            return "\(message.talkerDisplayName) · \(sender)"
        }
        let arrow = switch message.direction {
        case .incoming: "收到"
        case .outgoing: "发出"
        case .unknown: "会话"
        }
        return "\(message.talkerDisplayName) · \(arrow)"
    }

    private var formattedTime: String {
        Date(timeIntervalSince1970: TimeInterval(message.createTime))
            .formatted(date: .abbreviated, time: .shortened)
    }
}
