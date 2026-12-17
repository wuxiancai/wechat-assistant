import SwiftUI

struct SearchCriteriaView: View {
    @Environment(\.dismiss) private var dismiss

    @Binding var criteria: SearchCriteria
    @Binding var scope: ChatScope
    @Binding var messageType: MessageTypeFilter
    @Binding var talker: String?
    let talkers: [(id: String, name: String)]
    let onReset: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("搜索条件")
                    .font(.headline)
                Spacer()
                Text(criteriaSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .frame(height: 44)

            Divider()

            Form {
                Section("消息范围") {
                    Picker("会话类型", selection: $scope) {
                        ForEach(ChatScope.allCases) { value in
                            Text(value.title).tag(value)
                        }
                    }

                    Picker("指定会话", selection: $talker) {
                        Text("全部会话").tag(String?.none)
                        ForEach(talkers, id: \.id) { value in
                            Text(value.name).tag(Optional(value.id))
                        }
                    }

                    Picker("消息类型", selection: $messageType) {
                        ForEach(MessageTypeFilter.allCases) { value in
                            Text(value.title).tag(value)
                        }
                    }
                }

                Section("发送与时间") {
                    TextField("发送者名称或 wxid", text: $criteria.sender)
                        .disabled(criteria.direction == .outgoing)

                    Picker(
                        "收发方向",
                        selection: Binding(
                            get: { criteria.direction },
                            set: { value in
                                criteria.direction = value
                                if value == .outgoing {
                                    criteria.sender = ""
                                }
                            }
                        )
                    ) {
                        ForEach(SearchDirection.allCases) { value in
                            Text(value.title).tag(value)
                        }
                    }

                    Picker(
                        "时间范围",
                        selection: Binding(
                            get: { criteria.timeRange },
                            set: { value in
                                criteria.timeRange = value
                                if value == .custom,
                                   criteria.customDuration
                                       .trimmingCharacters(in: .whitespacesAndNewlines)
                                       .isEmpty {
                                    criteria.customDuration = "1天"
                                }
                            }
                        )
                    ) {
                        ForEach(SearchTimeRange.allCases) { value in
                            Text(value.title).tag(value)
                        }
                    }
                    .help("从当前时间向前滚动计算，不按自然日 0 点截断")

                    if criteria.timeRange == .custom {
                        TextField("例如：2小时、2天", text: $criteria.customDuration)
                        if criteria.hasInvalidCustomDuration {
                            Text("无法识别，请输入如“1小时”“2天”或“1天12小时”。")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }
                }

                Section("结果") {
                    Picker("排序方式", selection: $criteria.order) {
                        ForEach(SearchSortOrder.allCases) { value in
                            Text(value.title).tag(value)
                        }
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Button("恢复默认") {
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
        .frame(width: 430, height: 470)
    }

    private var criteriaSummary: String {
        let explicitCount = criteria.activeConditionCount
            + (scope == .all ? 0 : 1)
            + (messageType == .all ? 0 : 1)
            + (talker == nil ? 0 : 1)
        return explicitCount == 0 ? "默认条件" : "\(explicitCount) 个自定义条件"
    }
}
