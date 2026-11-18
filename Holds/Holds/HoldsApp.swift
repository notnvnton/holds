import SwiftUI

@main
struct HoldsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: delegate.model)
        } label: {
            if let symbol = delegate.model.menuBarAlertSymbol {
                Image(systemName: symbol)
            } else {
                Image(nsImage: MenuBarDateIcon.image(day: delegate.model.todayNumber))
            }
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(model: delegate.model)
        }
    }
}
