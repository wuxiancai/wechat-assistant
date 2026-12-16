import SwiftUI

struct RootView: View {
    @ObservedObject var model: AppViewModel

    var body: some View {
        MainWindowView(model: model)
            .task {
                await model.start()
            }
            .sheet(isPresented: $model.showSetup) {
                SetupWizardView(model: model, setup: model.setup)
            }
            .alert(
                "操作失败",
                isPresented: Binding(
                    get: { model.errorMessage != nil },
                    set: { if !$0 { model.errorMessage = nil } }
                )
            ) {
                Button("好") {
                    model.errorMessage = nil
                }
            } message: {
                Text(model.errorMessage ?? "")
            }
    }
}

struct NotReadyView: View {
    @ObservedObject var setup: SetupCoordinator
    let openSetup: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "exclamationmark.bubble")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.secondary)
            Text("微信助手尚未就绪")
                .font(.title3.weight(.semibold))
            Text("请完成运行条件检查。条件未满足时不会显示消息。")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let first = setup.firstBlockingCheck {
                Text("待处理：\(first.id.title)")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
            Button("查看运行条件") {
                openSetup()
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }
}
