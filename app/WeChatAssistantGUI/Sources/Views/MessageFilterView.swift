import SwiftUI

struct MessageFilterView: View {
    @Environment(\.dismiss) private var dismiss

    @Binding var filter: MessageKeywordFilter
    let onReset: () -> Void

    private let placeholders = [
        "例如：出售/销售",
        "例如：DDR5 64G",
        "例如：价格:2",
        "例如：深圳",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("自动匹配消息")
                    .font(.headline)
                Spacer()
                Text(filter.activeCount == 0 ? "未启用条件" : "\(filter.activeCount) 个条件")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Toggle("仅匹配群聊消息", isOn: $filter.groupOnly)
                .controlSize(.small)

            HStack(spacing: 8) {
                Text("条件关系")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("条件关系", selection: $filter.mode) {
                    ForEach(KeywordMatchMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
            }

            Divider()

            ForEach(Array(filter.conditions.indices), id: \.self) { index in
                HStack(spacing: 6) {
                    Text("条件 \(index + 1)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 40, alignment: .leading)

                    TextField(
                        placeholders[min(index, placeholders.count - 1)],
                        text: Binding(
                            get: {
                                guard filter.conditions.indices.contains(index) else {
                                    return ""
                                }
                                return filter.conditions[index]
                            },
                            set: { value in
                                guard filter.conditions.indices.contains(index) else {
                                    return
                                }
                                filter.conditions[index] = value
                            }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .multilineTextAlignment(.leading)

                    Button {
                        guard filter.conditions.indices.contains(index) else {
                            return
                        }
                        filter.conditions[index] = ""
                    } label: {
                        Image(systemName: "xmark.circle")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("清空条件 \(index + 1)")
                }
            }

            Divider()

            HStack {
                Button("清空条件") {
                    onReset()
                }
                .controlSize(.small)
                Spacer()
                Button("完成") {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .controlSize(.small)
            }
        }
        .padding(10)
        .frame(width: 330)
    }
}
