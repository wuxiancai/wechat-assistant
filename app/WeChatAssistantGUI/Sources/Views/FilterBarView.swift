import SwiftUI

struct FilterBarView: View {
    @ObservedObject var model: AppViewModel

    var body: some View {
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

            TextField(
                "搜索已加载消息",
                text: Binding(
                    get: { model.searchText },
                    set: {
                        model.searchText = $0
                        model.filter.localQuery = $0
                    }
                )
            )
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    Task { await model.submitSearch() }
                }

            if !model.searchText.isEmpty || model.isRemoteSearchActive {
                Button {
                    model.clearSearch()
                } label: {
                    Label("清除搜索", systemImage: "xmark.circle")
                }
                .help("恢复当前消息流")
            }

            Button {
                model.resetFilters()
            } label: {
                Label("清空筛选", systemImage: "arrow.counterclockwise")
            }
            .help("清空全部筛选和搜索")
        }
        .padding(.horizontal, 14)
        .frame(height: 50)
    }

    private var selectedTalkerTitle: String {
        guard let id = model.filter.talker else {
            return "全部会话"
        }
        return model.talkers.first(where: { $0.id == id })?.name ?? "当前会话"
    }
}
