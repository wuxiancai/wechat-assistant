import AppKit
import SwiftUI

struct FilterBarView: View {
    @ObservedObject var model: MessagePaneModel
    @State private var showingMessageFilter = false
    @State private var showingSearchCriteria = false

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text(model.role.title)
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                automaticMatch
                Button {
                    model.resetFilters()
                } label: {
                    Label("清空筛选", systemImage: "arrow.counterclockwise")
                }
                .help("清空本栏全部筛选和搜索条件")
            }

            HStack(spacing: 8) {
                Picker("会话范围", selection: $model.filter.scope) {
                    ForEach(ChatScope.allCases) { scope in
                        Text(scope.title).tag(scope)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 155)
                .help("筛选全部、私聊或群聊")

                Menu {
                    Picker("消息类型", selection: $model.filter.type) {
                        ForEach(MessageTypeFilter.allCases) { type in
                            Text(type.title).tag(type)
                        }
                    }
                } label: {
                    Label(model.filter.type.title, systemImage: "line.3.horizontal.decrease.circle")
                        .lineLimit(1)
                }
                .frame(width: 113)

                Menu {
                    Button("全部会话") { model.filter.talker = nil }
                    Divider()
                    ForEach(model.talkers, id: \.id) { talker in
                        Button(talker.name) { model.filter.talker = talker.id }
                    }
                } label: {
                    Label(selectedTalkerTitle, systemImage: "bubble.left.and.bubble.right")
                        .lineLimit(1)
                }
                .frame(width: 130)

                Spacer(minLength: 0)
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
                .help("设置本栏搜索范围和条件")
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

                TextField(
                    "输入关键词",
                    text: Binding(get: { model.searchText }, set: { model.updateSearchText($0) })
                )
                .textFieldStyle(.roundedBorder)
                .onSubmit(submitSearch)
                .help("多个条件用逗号分隔")
                .accessibilityLabel("\(model.role.title)搜索关键词")
                .accessibilityIdentifier("search-\(model.role.rawValue)")

                Button(action: submitSearch) {
                    Label("搜索消息", systemImage: "magnifyingglass")
                }
                .buttonStyle(.borderedProminent)
                .help("搜索消息；逗号分隔的多个条件需要同时满足")
                .disabled(model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button {
                    model.clearSearch()
                } label: {
                    Label("清除搜索", systemImage: "xmark.circle")
                        .labelStyle(.iconOnly)
                }
                .help("恢复本栏当前消息流")
                .disabled(model.searchText.isEmpty && !model.isRemoteSearchActive)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var automaticMatch: some View {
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
        .help(
            model.activeMessageKeywordCount > 0
                ? "本栏已加载消息中有 \(model.matchedMessageCount) 条符合条件"
                : "按自定义要求自动显示匹配的群消息"
        )
        .popover(isPresented: $showingMessageFilter, arrowEdge: .top) {
            MessageFilterView(filter: $model.filter.keywordFilter) {
                model.filter.keywordFilter = MessageKeywordFilter()
            }
        }
    }

    private func submitSearch() {
        Task { await model.submitSearch() }
    }

    private var selectedTalkerTitle: String {
        guard let id = model.filter.talker else { return "全部会话" }
        return model.talkers.first(where: { $0.id == id })?.name ?? "当前会话"
    }
}
