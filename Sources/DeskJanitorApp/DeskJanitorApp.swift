import SwiftUI

@main
struct DeskJanitorApp: App {
    private let viewModel = JanitorViewModel()

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(viewModel: viewModel)
        } label: {
            Image(nsImage: MenuBarIcon.broom(isWatching: !viewModel.config.isPaused))
        }
        .menuBarExtraStyle(.window)

        Window("DeskJanitor — Rules & Settings", id: "settings") {
            RulesSettingsView(viewModel: viewModel)
        }
        .defaultSize(width: 660, height: 560)
    }
}
