import AppKit
import GoogleCalendar
import HoldsUI
import SwiftUI
import SyncCore

/// Over the day while a calendar is missing. Gone once it is picked.
struct DayGapCard: View {
    let model: AppModel
    let gap: DayGap
    /// The window has room for the buttons beside the words.
    var wide = false
    let pick: () -> Void

    private var offersSignIn: Bool {
        gap == .noWorkCalendar && model.google.isAvailable && model.google.signedInAddress == nil
    }

    /// What came of the last sign-in or search, if it left nothing picked.
    private var note: String? {
        guard gap == .noWorkCalendar else { return nil }
        return model.isFindingWorkCalendar ? WorkAccountText.finding : model.google.message ?? model.workCalendarNote
    }

    var body: some View {
        DayCard(title: gap.title, text: gap.text, note: note, wide: wide) {
            Button(gap.button, action: pick)
                .buttonStyle(HoldsButtonStyle(prominent: true))
                .disabled(model.isFindingWorkCalendar)
            if offersSignIn {
                Button(WorkAccountText.signIn) { model.signInToGoogle() }
                    .buttonStyle(HoldsButtonStyle())
                    .disabled(model.google.status == .signingIn)
            }
        }
    }
}

/// Over the day once the calendars are picked: add the blocks, then
/// notifications.
struct SetupStepCard: View {
    let model: AppModel
    let step: SetupStep
    var wide = false

    var body: some View {
        DayCard(title: step.title(plans: model.plansToBlock),
                text: step.text(plans: model.plansToBlock, on: AppModel.deviceName), wide: wide) {
            Button(step.button(plans: model.plansToBlock)) {
                switch step {
                case .addBlocks: model.allowBlocks()
                case .notifications: Task { await model.setNotifiesMeetings(true) }
                }
            }
            .buttonStyle(HoldsButtonStyle(prominent: true))
            if step == .notifications {
                Button(SetupStep.notNow) { model.closeNotificationsOffer() }
                    .buttonStyle(HoldsButtonStyle())
            }
        }
    }
}

/// Words and one or two buttons of one size on the faint sage surface.
private struct DayCard<Buttons: View>: View {
    let title: String
    let text: String
    var note: String? = nil
    let wide: Bool
    @ViewBuilder let buttons: () -> Buttons

    var body: some View {
        Group {
            if wide {
                // Two lines at most, and never at its full height by force: the
                // window's side panel measures the day at no width at all, where
                // wrapped words would claim more height than the window has.
                HStack(spacing: 18) {
                    words
                        .lineLimit(2)
                    HStack(spacing: 8) { Group { buttons() }.frame(width: 172) }
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    words
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: 6) { buttons() }
                }
            }
        }
        .padding(wide ? 14 : 12)
        .background(DayGapSurface(radius: 10))
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            if let note {
                Text(note)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
