import SwiftUI

@main
struct HoldsPhoneApp: App {
    @State private var model: PhoneModel

    /// The background task is registered while the app launches, before it
    /// finishes launching, as iOS requires (build G).
    init() {
        let model = PhoneModel()
        _model = State(initialValue: model)
        BackgroundRefresh.register(model: model)
    }

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
        }
    }
}
