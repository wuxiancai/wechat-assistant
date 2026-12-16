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
        VStack(spacing: 0) {
            HStack {
                Text("自动匹配消息")
                    .font(.headline)
                Spacer()
                Text(filter.activeCount == 0 ? "未启用条件" : "\(filter.activeCount) 个条件")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .frame(height: 44)

            Divider()

            Form {
                Section("消息范围") {
                    Toggle("仅匹配群聊消息", isOn: $filter.groupOnly)
                }

                Section("组合方式") {
                    Picker("条件关系", selection: $filter.mode) {
                        ForEach(KeywordMatchMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("关键词条件") {
                    ForEach(Array(filter.conditions.indices), id: \.self) { index in
                        HStack(spacing: 8) {
                            Text("条件 \(index + 1)")
                                .frame(width: 58, alignment: .leading)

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

                            Button {
                                guard filter.conditions.indices.contains(index) else {
                                    return
                                }
                                filter.conditions[index] = ""
                            } label: {
                                Image(systemName: "xmark.circle")
                            }
                            .buttonStyle(.plain)
                            .help("清空条件 \(index + 1)")
                        }
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Button("清空条件") {
                    onReset()
                }
                Spacer()
                Button("完成") {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 440, height: 475)
    }
}
