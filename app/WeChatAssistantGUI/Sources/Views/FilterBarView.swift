import AppKit
import SwiftUI

struct FilterBarView: View {
    @ObservedObject var model: AccountRuntime
    @State private var showingMessageFilter = false
    @State private var showingSearchCriteria = false

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Picker("会话范围", selection: $model.filter.scope) {
                    ForEach(ChatScope.allCases) { scope in
                        Text(scope.title).tag(scope)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 210)
                .help("筛选全部、私聊或群聊")

                Menu {
                    Picker("消息类型", selection: $model.filter.type) {
                        ForEach(MessageTypeFilter.allCases) { type in
                            Text(type.title).tag(type)
                        }
                    }
                } label: {
                    Label(model.filter.type.title, systemImage: "line.3.horizontal.decrease.circle")
                }
                .menuStyle(.borderlessButton)
                .frame(width: 125)

                Menu {
                    Button("全部会话") {
                        model.filter.talker = nil
                    }
                    Divider()
                    ForEach(model.talkers, id: \.id) { talker in
                        Button(talker.name) {
                            model.filter.talker = talker.id
                        }
                    }
                } label: {
                    Label(selectedTalkerTitle, systemImage: "bubble.left.and.bubble.right")
                }
                .menuStyle(.borderlessButton)
                .frame(width: 135)

                Button {
                    showingMessageFilter.toggle()
                } label: {
                    Label(
                        model.activeMessageKeywordCount == 0
                            ? "自动匹配"
                            : "自动匹配 \(model.activeMessageKeywordCount)",
                        systemImage: "text.magnifyingglass"
                    )
                }
                .buttonStyle(.bordered)
                .help("按自定义要求自动显示匹配的群消息")
                .popover(isPresented: $showingMessageFilter, arrowEdge: .top) {
                    MessageFilterView(
                        filter: $model.filter.keywordFilter
                    ) {
                        model.filter.keywordFilter = MessageKeywordFilter()
                    }
                }

                if model.activeMessageKeywordCount > 0 {
                    Text("\(model.matchedMessageCount) 条匹配")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .help("当前已加载消息中符合自动匹配条件的数量")
                }

                Spacer()

                Button {
                    model.resetFilters()
                } label: {
                    Label("清空筛选", systemImage: "arrow.counterclockwise")
                }
                .help("清空全部筛选和搜索条件")
            }

            HStack(spacing: 8) {
                Button {
                    showingSearchCriteria.toggle()
                } label: {
                    Label(
                        model.activeSearchConditionCount == 0
                            ? "搜索条件"
                            : "搜索条件 \(model.activeSearchConditionCount)",
                        systemImage: "slider.horizontal.3"
                    )
                }
                .buttonStyle(.bordered)
                .help("设置搜索范围的多个条件")
                .popover(isPresented: $showingSearchCriteria, arrowEdge: .top) {
                    SearchCriteriaView(
                        criteria: $model.searchCriteria,
                        scope: $model.filter.scope,
                        messageType: $model.filter.type,
                        talker: $model.filter.talker,
                        talkers: model.talkers,
                        onReset: model.resetSearchCriteria
                    )
                }

                SearchQueryField(
                    text: Binding(
                        get: { model.searchText },
                        set: {
                            model.searchText = $0
                            model.filter.localQuery = $0
                        }
                    ),
                    onSubmit: {
                        Task { await model.submitSearch() }
                    }
                )

                Button {
                    Task { await model.submitSearch() }
                } label: {
                    Label("搜索消息", systemImage: "magnifyingglass")
                }
                .help("搜索消息；逗号分隔的多个条件需要同时满足")
                .disabled(model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                if !model.searchText.isEmpty || model.isRemoteSearchActive {
                    Button {
                        model.clearSearch()
                    } label: {
                        Label("清除搜索", systemImage: "xmark.circle")
                    }
                    .help("恢复当前消息流")
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var selectedTalkerTitle: String {
        guard let id = model.filter.talker else {
            return "全部会话"
        }
        return model.talkers.first(where: { $0.id == id })?.name ?? "当前会话"
    }
}

private struct SearchQueryField: View {
    @Binding var text: String
    let onSubmit: () -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            TextField("", text: $text)
                .textFieldStyle(.plain)
                .frame(maxWidth: .infinity, alignment: .leading)
                .focused($isFocused)
                .onSubmit(onSubmit)
                .accessibilityLabel("搜索消息正文；输入关键词，多个条件用逗号分隔")

            Text("输入关键词，多个条件用逗号分隔")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 24)
        .background(
            RoundedRectangle(cornerRadius: 5)
                .fill(Color(nsColor: .textBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 5)
                .stroke(
                    isFocused ? Color.accentColor : Color(nsColor: .separatorColor),
                    lineWidth: isFocused ? 2 : 1
                )
        )
        .contentShape(Rectangle())
        .onTapGesture {
            isFocused = true
        }
    }
}
