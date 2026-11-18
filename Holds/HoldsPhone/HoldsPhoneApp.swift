import SwiftUI

@main
struct HoldsPhoneApp: App {
    @State private var model = PhoneModel()

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
        }
    }
}
