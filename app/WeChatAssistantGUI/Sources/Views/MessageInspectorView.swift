import AppKit
import SwiftUI

struct MessageInspectorView: View {
    let message: TimelineMessage
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("消息详情")
                    .font(.headline)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(message.snippet, forType: .string)
                } label: {
                    Label("复制正文", systemImage: "doc.on.doc")
                }
                .help("复制正文")

                Button(action: onClose) {
                    Label("关闭", systemImage: "xmark")
                }
                .help("关闭消息详情")
                .accessibilityLabel("关闭消息详情")
            }
            .padding(14)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    detailRow("会话", message.talkerDisplayName)
                    detailRow("发送者", message.senderDisplayName)
                    detailRow("时间", formattedTime)
                    detailRow("类型", message.readableType)
                    detailRow("方向", directionTitle)
                    Divider()
                    Text("正文")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(message.snippet)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(14)
            }
        }
        .background(.regularMaterial)
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .textSelection(.enabled)
        }
    }

    private var formattedTime: String {
        Date(timeIntervalSince1970: TimeInterval(message.createTime))
            .formatted(date: .complete, time: .standard)
    }

    private var directionTitle: String {
        switch message.direction {
        case .incoming: "收到"
        case .outgoing: "发出"
        case .unknown: "未知"
        }
    }
}
