import CalendarBridge
import HoldsUI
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
            // The undo ring sits above everything on the home screen, apart
            // from the grid's own views (build V1: it did not show inside My day).
            if model.isOnboarded, model.access == .full, let change = model.pendingChange {
                UndoPill(change: change) { model.undoChange() }
                    .id(change.id)
                    .padding(.trailing, 20)
                    .padding(.bottom, 30)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
            }
        }
        .animation(.easeOut(duration: 0.18), value: model.pendingChange)
        // Only the dark look is drawn so far; the light one comes later.
        .preferredColorScheme(.dark)
        .task { model.becameActive() }
        // A tap in the My day widget (build 5B).
        .onOpenURL { model.open($0) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                model.becameActive()
                // Build G1: every time Holds comes onto the screen, in the background log.
                if model.isOnboarded {
                    model.noteOpened()
                    // Build 5B: what the widget noted about itself since.
                    model.collectWidgetNotes()
                }
            }
            // iOS may stop the app once it leaves the screen: a move or a
            // deletion still counting down is written now.
            if phase == .background {
                model.commitPendingChange()
                // The next background run is asked for each time Holds leaves the screen (build G).
                model.scheduleBackgroundRefresh()
            }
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
