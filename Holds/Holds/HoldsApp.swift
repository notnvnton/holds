import SwiftUI

@main
struct HoldsApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            if let symbol = model.menuBarAlertSymbol {
                Image(systemName: symbol)
            } else {
                Image(nsImage: MenuBarDateIcon.image(day: model.todayNumber))
            }
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(model: model)
        }
    }
}
