import GoogleCalendar
import HoldsUI
import SwiftUI
import SyncCore

/// Over the day while a calendar is missing. Gone once it is picked.
struct DayGapCard: View {
    let model: PhoneModel
    let gap: DayGap
    /// In Month the list under the grid needs the room: the title and the
    /// buttons in one row.
    var compact = false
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
        DayCard(title: gap.title, text: gap.text, note: note, compact: compact) {
            Button(gap.button, action: pick)
                .buttonStyle(GapButtonStyle(prominent: true, compact: compact))
                .disabled(model.isFindingWorkCalendar)
            if offersSignIn {
                Button(WorkAccountText.signIn) { model.signInToGoogle() }
                    .buttonStyle(GapButtonStyle(prominent: false, compact: compact))
                    .disabled(model.google.status == .signingIn)
            }
        }
    }
}

/// Over the day once the calendars are picked: add the blocks, then
/// notifications.
struct SetupStepCard: View {
    let model: PhoneModel
    let step: SetupStep
    var compact = false

    var body: some View {
        DayCard(title: step.title(plans: model.previewNewCount),
                text: step.text(plans: model.previewNewCount, on: PhoneModel.deviceName), compact: compact) {
            Button(step.button(plans: model.previewNewCount)) {
                switch step {
                case .addBlocks: model.allowBlocks()
                case .notifications: Task { await model.setNotifiesMeetings(true) }
                }
            }
            .buttonStyle(GapButtonStyle(prominent: true, compact: compact))
            if step == .notifications {
                Button(SetupStep.notNow) { model.closeNotificationsOffer() }
                    .buttonStyle(GapButtonStyle(prominent: false, compact: compact))
            }
        }
    }
}

/// Words and one or two buttons of one size on the faint sage surface.
private struct DayCard<Buttons: View>: View {
    let title: String
    let text: String
    var note: String? = nil
    let compact: Bool
    @ViewBuilder let buttons: () -> Buttons

    var body: some View {
        let row = compact ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 8))
        VStack(alignment: .leading, spacing: compact ? 10 : 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: compact ? 16 : 17, weight: .semibold))
                    .foregroundStyle(Ink.primary)
                if !compact {
                    Text(text)
                        .font(.system(size: 15))
                        .foregroundStyle(Ink.secondary)
                }
                if let note {
                    Text(note)
                        .font(.system(size: 13))
                        .foregroundStyle(Ink.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            row { buttons() }
        }
        .padding(.horizontal, compact ? 16 : 18)
        .padding(.vertical, compact ? 14 : 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DayGapSurface(radius: 22))
        .animation(.easeInOut(duration: 0.28), value: compact)
    }
}

/// Two capsules of one size, the first one sage.
private struct GapButtonStyle: ButtonStyle {
    let prominent: Bool
    let compact: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 14 : 16, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 8)
            .foregroundStyle(prominent ? Color.white : Ink.primary)
            .frame(maxWidth: .infinity, minHeight: compact ? 40 : 46)
            .background {
                if prominent {
                    Capsule().fill(LinearGradient(colors: [HoldsPalette.rgb(82, 123, 113), HoldsPalette.rgb(65, 101, 92)],
                                                  startPoint: .top, endPoint: .bottom))
                } else {
                    Capsule().fill(Ink.veil(0.16))
                }
            }
            .overlay(Capsule().fill(Color.white.opacity(configuration.isPressed ? 0.10 : 0)))
            .scaleEffect(configuration.isPressed ? 0.975 : 1)
            .opacity(isEnabled ? 1 : 0.55)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
            .contentShape(Capsule())
    }
}
