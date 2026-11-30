import SwiftUI

@main
struct HoldsPhoneApp: App {
    @State private var model: PhoneModel

    /// The background task is registered while the app launches, before it
    /// finishes launching, as iOS requires (build G).
    init() {
        // The same model the Shortcuts action uses (stage 5).
        let model = PhoneModel.shared
        _model = State(initialValue: model)
        BackgroundRefresh.register(model: model)
        #if DEBUG && targetEnvironment(simulator)
        DemoSeed.runIfAsked()  // screenshots only, see DemoSeed.swift
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
        }
    }
}
