import SwiftUI

struct MessageStreamView: View {
    @ObservedObject var model: AppViewModel

    var body: some View {
        Group {
            if model.displayedMessages.isEmpty {
                ContentUnavailableView(
                    model.isRemoteSearchActive ? "没有搜索结果" : "暂无消息",
                    systemImage: model.isRemoteSearchActive ? "magnifyingglass" : "tray",
                    description: Text(
                        model.isRemoteSearchActive
                            ? "尝试更短的关键词或清空筛选。"
                            : "收到的新消息会实时显示在这里。"
                    )
                )
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(model.displayedMessages) { message in
                                MessageRowView(
                                    message: message,
                                    selected: model.selectedMessage?.id == message.id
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
                    .onChange(of: model.displayedMessages.count) {
                        if let last = model.displayedMessages.last {
                            withAnimation(.easeOut(duration: 0.15)) {
                                proxy.scrollTo(last.id, anchor: .bottom)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxHeight: .infinity)
    }
}

struct MessageRowView: View {
    let message: TimelineMessage
    let selected: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            avatar
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(headerTitle)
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
                Text(message.snippet)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(selected ? Color.accentColor.opacity(0.12) : Color.clear)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(headerTitle)，\(message.readableType)，\(formattedTime)，\(message.snippet)"
        )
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
