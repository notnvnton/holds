import HoldsUI
import SwiftUI
import UIKit

/// Stage 5, build 5D: the two how-to screens from the mockup "iPhone v2 ·
/// Shortcut, Siri and widget how-to", approved 2026-11-27. They open from
/// the Done step of onboarding and from Settings › Quick access, so the
/// steps can be found again after onboarding was skimmed (Anton, 22:13).
enum HowTo: String, Identifiable {
    case shortcut
    case widget

    var id: String { rawValue }

    var title: String {
        switch self {
        case .shortcut: return "Shortcut and Siri"
        case .widget: return "Add the widget"
        }
    }
}

/// One how-to screen. In a sheet it shows Done; pushed from Settings it has
/// the system back button.
struct HowToView: View {
    let topic: HowTo
    var inSheet = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.section) {
                switch topic {
                case .shortcut: shortcut
                case .widget: widget
                }
            }
            .padding(.horizontal, Space.screen)
            .padding(.vertical, 24)
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if topic == .shortcut {
                Button("Open Shortcuts") {
                    // Apple's Shortcuts URL scheme: the editor for a new shortcut.
                    if let url = URL(string: "shortcuts://create-shortcut") { openURL(url) }
                }
                .buttonStyle(SagePrimaryButtonStyle())
                .padding(.horizontal, Space.screen)
                .padding(.top, Space.section)
                .padding(.bottom, 10)
                .background {
                    LinearGradient(colors: [Tone.bottom.opacity(0), Tone.bottom.opacity(0.9), Tone.bottom],
                                   startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.3))
                        .ignoresSafeArea(edges: .bottom)
                        .allowsHitTesting(false)
                }
            }
        }
        .background(HoldsBackground())
        .navigationTitle(topic.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if inSheet {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .tint(Tone.link)
                }
            }
        }
    }

    @ViewBuilder private var shortcut: some View {
        GroupCard(label: "Update blocks when you close Calendar") {
            CardNote(text: "iPhone runs Holds in the background only now and then. This shortcut runs Sync Holds each time you close Calendar, so a new plan gets its block right away. It takes a minute, once.")
            RowDivider()
            StepRow(number: 1, text: "Open Shortcuts and tap **+**.")
            RowDivider()
            StepRow(number: 2, text: "Add the action **Sync Holds**.")
            RowDivider()
            StepRow(number: 3, text: "Add the trigger **When Calendar is Closed**.")
            RowDivider()
            StepRow(number: 4, text: "Turn **Automation** on and **Notify** off.")
        }
        GroupCard(label: "Add plans with Siri") {
            CardNote(text: "Say “Block time in Holds”. Siri asks what the plan is and when it starts. Say the time with the plan, like “Lunch with Max tomorrow at 1 PM”, and Siri won't ask again.")
            RowDivider()
            CardNote(text: "The first time, iPhone asks to turn on Holds with Siri. Tap Turn On.")
        }
    }

    @ViewBuilder private var widget: some View {
        GroupCard(label: "Home Screen",
                  note: "Small shows what's next. Medium and Large show your day and a + for a new plan.") {
            StepRow(number: 1, text: "Touch and hold an empty spot on the Home Screen until the apps jiggle.")
            RowDivider()
            StepRow(number: 2, text: "Tap **Edit**, then **Add Widget**.")
            RowDivider()
            StepRow(number: 3, text: "Find **Holds**, pick a size, tap **Add Widget**.")
        }
        GroupCard(label: "Lock Screen",
                  note: "Shows your next plan whenever you pick up your phone. Colleagues never see it: it's your phone.") {
            StepRow(number: 1, text: "Touch and hold the Lock Screen, tap **Customize**, then **Lock Screen**.")
            RowDivider()
            StepRow(number: 2, text: "Tap the widget area and add **Holds**.")
        }
    }
}

/// A numbered step: a small sage disc and the text, bold where the screen
/// names a button.
private struct StepRow: View {
    let number: Int
    let text: LocalizedStringKey

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(HoldsPalette.adaptive(dark: HoldsPalette.rgb(191, 227, 218), light: HoldsPalette.rgb(39, 110, 97)))
                .frame(width: 24, height: 24)
                .background(Circle().fill(HoldsPalette.rgb(125, 189, 175, 0.22)))
            Text(text)
                .font(.system(size: 16))
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.card)
        .padding(.vertical, 11)
        .accessibilityElement(children: .combine)
    }
}

/// The how-to in a sheet of its own, for onboarding.
struct HowToSheet: View {
    let topic: HowTo

    var body: some View {
        NavigationStack {
            HowToView(topic: topic, inSheet: true)
        }
    }
}
