import CalendarBridge
import SwiftUI

/// Onboarding until it is finished, then the home screen. Without full
/// calendar access only the screen that explains it.
struct RootView: View {
    @Bindable var model: PhoneModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            HoldsBackground()
            content
        }
        // Only the dark look is drawn so far; the light one comes later.
        .preferredColorScheme(.dark)
        .task { model.becameActive() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.becameActive() }
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.isOnboarded {
            if model.access == .full {
                HomeView(model: model)
            } else {
                NoAccessView(model: model)
            }
        } else {
            switch model.access {
            case .notDetermined, .full:
                OnboardingView(model: model)
            case .writeOnly, .denied, .restricted:
                NoAccessView(model: model)
            }
        }
    }
}
