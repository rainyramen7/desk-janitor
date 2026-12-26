import SwiftUI

@main
struct DeskJanitorApp: App {
    private let viewModel = JanitorViewModel()

    var body: some Scene {
        MenuBarExtra("DeskJanitor", systemImage: viewModel.config.isPaused ? "tray" : "sparkles.rectangle.stack") {
            MenuBarView(viewModel: viewModel)
        }
        .menuBarExtraStyle(.window)

        Window("DeskJanitor — Rules & Settings", id: "settings") {
            RulesSettingsView(viewModel: viewModel)
        }
        .defaultSize(width: 660, height: 560)
    }
}
