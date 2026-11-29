import AppKit
import HoldsUI
import SwiftUI
import SyncCore

/// The time shown next to a plan while it is dragged.
struct TimeBubble: View {
    let text: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(scheme == .dark ? Color(white: 0.1) : .white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(scheme == .dark ? Color(white: 0.92) : Color(white: 0.2))
            )
            .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
            .fixedSize()
    }
}

/// Ten seconds to change your mind. Nothing is written until the ring runs out.
struct UndoPill: View {
    let move: PendingMove
    let onUndo: () -> Void

    var body: some View {
        // A new move starts its own ring instead of continuing the old one.
        UndoPillContent(move: move, onUndo: onUndo).id(move.id)
    }
}

/// The ring drains in one linear animation and the seconds change once a
/// second, instead of redrawing the whole pill on every frame.
private struct UndoPillContent: View {
    let move: PendingMove
    let onUndo: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var drained = false

    private var headline: String {
        guard let newStart = move.newStart else { return "\(move.title) will be deleted" }
        // Build 6M.1: a move to another day names the day, as on iPhone.
        let from = move.reminder?.due ?? move.info.occurrenceStart
        if !Calendar.current.isDate(newStart, inSameDayAs: from) {
            return "\(move.title) moves to \(DayText.short(newStart)), \(ClockText.time(newStart))"
        }
        return "\(move.title) moves to \(ClockText.time(newStart))"
    }

    /// When the countdown began; the seconds tick on whole seconds from here.
    private var began: Date { move.deadline.addingTimeInterval(-AppModel.undoSeconds) }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(headline)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                TimelineView(.periodic(from: began, by: 1)) { context in
                    let seconds = Int(max(move.deadline.timeIntervalSince(context.date), 0).rounded(.up))
                    Text(move.futureEvents
                         ? "This and every later one, in \(seconds) s"
                         : "In \(seconds) \(seconds == 1 ? "second" : "seconds")")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
            Button(action: onUndo) {
                ZStack {
                    Circle()
                        .stroke(Color.primary.opacity(0.15), lineWidth: 2.5)
                    Circle()
                        .trim(from: 0, to: drained ? 0 : startFraction)
                        .stroke(HoldsPalette.hold(scheme).bar, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 11, weight: .bold))
                }
                .frame(width: 30, height: 30)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Undo")
        }
        .padding(.leading, 11)
        .padding(.trailing, 5)
        .padding(.vertical, 5)
        .background(
            Capsule().fill(scheme == .dark ? Color(white: 0.20) : Color(white: 0.97))
        )
        .overlay(Capsule().stroke(Color.primary.opacity(0.14), lineWidth: 0.5))
        .shadow(color: .black.opacity(scheme == .dark ? 0.4 : 0.18), radius: 8, y: 3)
        .onAppear {
            withAnimation(.linear(duration: remaining)) { drained = true }
        }
    }

    /// Time left when the pill appears; the ring starts from that share.
    private var remaining: TimeInterval { max(move.deadline.timeIntervalSinceNow, 0) }
    private var startFraction: CGFloat { CGFloat(remaining / AppModel.undoSeconds) }
}

/// Asked when a repeating plan is dropped somewhere new.
struct SeriesCard: View {
    let question: SeriesQuestion
    let onAnswer: (Bool?) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let day = question.info.occurrenceStart.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        let message: String = {
            if question.edit != nil {
                return "Change only on \(day), or this one and every later one?"
            }
            guard let newStart = question.newStart else {
                return "Delete only on \(day), or this one and every later one?"
            }
            let time = ClockText.time(newStart)
            return "Move to \(time) only on \(day), or on this day and every later one?"
        }()
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(question.title) repeats")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text(message)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 6) {
                Button("Only this one") { onAnswer(false) }
                    .buttonStyle(HoldsButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
                Button("This and all later ones") { onAnswer(true) }
                    .buttonStyle(HoldsButtonStyle())
                Button("Cancel") { onAnswer(nil) }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(14)
        .frame(width: 248)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(LinearGradient(
                    colors: scheme == .dark
                        ? [HoldsPalette.rgb(54, 55, 60), HoldsPalette.rgb(43, 44, 48)]
                        : [HoldsPalette.rgb(252, 252, 253), HoldsPalette.rgb(243, 243, 246)],
                    startPoint: .top, endPoint: .bottom))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(Color.white.opacity(scheme == .dark ? 0.14 : 0.8), lineWidth: 0.5)
                .mask(LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .center))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(Color.black.opacity(scheme == .dark ? 0.5 : 0.12), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(scheme == .dark ? 0.45 : 0.2), radius: 16, y: 6)
    }
}

/// Matte, slightly raised buttons in the spirit of macOS: a soft top-to-bottom
/// gradient, a light top edge, a hairline outline and a small drop shadow.
/// The prominent one uses a muted sage.
struct HoldsButtonStyle: ButtonStyle {
    var prominent = false
    /// Stretch to the full width (dialog buttons) or hug the label (toolbars).
    var fill = true
    /// 22 pt high for toolbars, 26 pt for dialogs.
    var compact = false
    /// Muted red, for an action that cannot be taken back.
    var destructive = false

    func makeBody(configuration: Configuration) -> some View {
        HoldsButtonBody(configuration: configuration, prominent: prominent, fill: fill, compact: compact,
                        destructive: destructive)
    }
}

private struct HoldsButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let prominent: Bool
    let fill: Bool
    let compact: Bool
    let destructive: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let dark = scheme == .dark
        let strong = prominent || destructive
        let colors: [Color] = destructive
            ? (dark
                ? [HoldsPalette.rgb(196, 98, 90), HoldsPalette.rgb(164, 74, 68)]
                : [HoldsPalette.rgb(216, 112, 102), HoldsPalette.rgb(192, 88, 80)])
            : prominent
            ? (dark
                ? [HoldsPalette.rgb(104, 148, 138), HoldsPalette.rgb(80, 122, 113)]
                : [HoldsPalette.rgb(116, 164, 152), HoldsPalette.rgb(92, 140, 129)])
            : (dark
                ? [Color.white.opacity(0.15), Color.white.opacity(0.09)]
                : [Color.white, HoldsPalette.rgb(243, 243, 245)])
        let radius: CGFloat = compact ? 5.5 : 6.5
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        configuration.label
            .font(.system(size: compact ? 12 : 12.5, weight: strong ? .semibold : .regular))
            .foregroundStyle(strong ? Color.white.opacity(0.96) : Color.primary)
            .lineLimit(1)
            .padding(.horizontal, fill ? 0 : 9)
            .frame(maxWidth: fill ? .infinity : nil, minHeight: compact ? 22 : 26)
            .background(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom), in: shape)
            // Light catching the top edge makes the button read as raised.
            .overlay(
                shape
                    .stroke(Color.white.opacity(strong ? 0.28 : (dark ? 0.20 : 0.9)), lineWidth: 0.5)
                    .mask(LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .center))
            )
            .overlay(shape.stroke(Color.black.opacity(dark ? 0.45 : 0.14), lineWidth: 0.5))
            .shadow(color: .black.opacity(dark ? 0.28 : 0.12), radius: dark ? 1.5 : 1.2, y: dark ? 1 : 0.8)
            .brightness(configuration.isPressed ? (dark ? 0.06 : -0.05) : 0)
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(shape)
    }
}

/// A small round button for the window header, with a hover hint.
struct CircleIconButton: View {
    let systemImage: String
    let label: String
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 20, height: 20)
                .background(
                    Circle().fill(LinearGradient(
                        colors: dark
                            ? [Color.white.opacity(0.16), Color.white.opacity(0.09)]
                            : [Color.white, HoldsPalette.rgb(243, 243, 245)],
                        startPoint: .top, endPoint: .bottom))
                )
                .overlay(Circle().stroke(Color.black.opacity(dark ? 0.45 : 0.14), lineWidth: 0.5))
                .shadow(color: .black.opacity(dark ? 0.28 : 0.12), radius: 1.2, y: 0.8)
        }
        .buttonStyle(.plain)
        .holdsTooltip(label)
        .accessibilityLabel(label)
    }
}

/// The plan being created or edited, drawn at its true size.
struct DraftBlock: View {
    let draft: DraftPlan
    let height: CGFloat
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let tint = HoldsPalette.hold(scheme)
        Text(draft.title.isEmpty ? "New plan" : draft.title)
            .font(.system(size: height < 15 ? 8.5 : 11, weight: .semibold))
            .foregroundStyle(tint.title.opacity(draft.title.isEmpty ? 0.6 : 1))
            .lineLimit(1)
            .padding(.leading, 10)
            .padding(.top, height >= 18 ? 2 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: height >= 18 ? .topLeading : .leading)
            .background(LinearGradient(colors: [tint.top, tint.bottom], startPoint: .top, endPoint: .bottom))
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: 1.5).fill(tint.bar).frame(width: 3)
                    .padding(.vertical, 2).padding(.leading, 2.5)
            }
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(tint.bar, lineWidth: 1.5))
    }
}

/// The editor card under the plan: name, times, calendar, Save.
struct DraftCard: View {
    let draft: DraftPlan
    let onSave: (String) -> Void
    let onCancel: () -> Void
    /// A new start typed in; the length stays the same.
    let onMove: (Date) -> Void
    /// A new end typed in.
    let onEnd: (Date) -> Void
    /// Kept by the grid, so the name survives the card being hidden during a drag.
    @Binding var title: String
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var scheme

    init(draft: DraftPlan, title: Binding<String>, onSave: @escaping (String) -> Void,
         onCancel: @escaping () -> Void, onMove: @escaping (Date) -> Void, onEnd: @escaping (Date) -> Void) {
        self.draft = draft
        _title = title
        self.onSave = onSave
        self.onCancel = onCancel
        self.onMove = onMove
        self.onEnd = onEnd
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(draft.editing == nil ? "New plan" : "Name", text: $title)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))
                .focused($focused)
                .onSubmit { onSave(title) }
                .onExitCommand { onCancel() }
            HStack(spacing: 4) {
                DatePicker("Starts", selection: Binding(get: { draft.start }, set: { onMove($0) }),
                           displayedComponents: .hourAndMinute)
                Text("to").font(.system(size: 11)).foregroundStyle(.secondary)
                DatePicker("Ends", selection: Binding(get: { draft.end }, set: { onEnd($0) }),
                           displayedComponents: .hourAndMinute)
                Spacer(minLength: 4)
                Text(draft.calendarTitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .datePickerStyle(.field)
            .labelsHidden()
            .controlSize(.small)
            HStack(spacing: 6) {
                Spacer()
                Button("Cancel") { onCancel() }
                    .buttonStyle(HoldsButtonStyle(fill: false, compact: true))
                    .keyboardShortcut(.cancelAction)
                Button(draft.editing == nil ? "Add" : "Save") { onSave(title) }
                    .buttonStyle(HoldsButtonStyle(prominent: true, fill: false, compact: true))
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(LinearGradient(
                    colors: scheme == .dark
                        ? [HoldsPalette.rgb(54, 55, 60), HoldsPalette.rgb(43, 44, 48)]
                        : [HoldsPalette.rgb(252, 252, 253), HoldsPalette.rgb(243, 243, 246)],
                    startPoint: .top, endPoint: .bottom))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(Color.black.opacity(scheme == .dark ? 0.5 : 0.12), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(scheme == .dark ? 0.4 : 0.18), radius: 10, y: 4)
        .onAppear { focused = true }
    }
}

/// Asked before quitting, because quitting stops the sync. Laid out like a
/// macOS alert: icon, title, text, two equal buttons. Return or Esc cancel;
/// the red Quit needs a click, so a stray Return never stops the sync.
struct QuitCard: View {
    let onQuit: () -> Void
    let onCancel: () -> Void
    @Environment(\.colorScheme) private var scheme
    @AppStorage("dayLeadingZero") private var leadingZero = false

    var body: some View {
        VStack(spacing: 0) {
            // The same icon with today's date as in the Dock, as macOS alerts
            // show the app's own icon.
            DockDateIcon(date: Date(), dark: scheme == .dark, leadingZero: leadingZero)
                .frame(width: 60, height: 60)
                .padding(.bottom, 8)
            .accessibilityHidden(true)

            Text("Quit Holds?")
                .font(.system(size: 13, weight: .bold))
                .padding(.bottom, 6)
            Text("Holds will stop blocking your work calendar until you open it again. Existing blocks stay in place.")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 16)

            HStack(spacing: 8) {
                Button("Cancel", action: onCancel)
                    .buttonStyle(HoldsButtonStyle())
                    .keyboardShortcut(.defaultAction)
                Button("Quit", action: onQuit)
                    .buttonStyle(HoldsButtonStyle(destructive: true))
            }
            // Esc cancels too.
            Button("", action: onCancel)
                .keyboardShortcut(.cancelAction)
                .frame(width: 0, height: 0)
                .opacity(0)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 18)
        .padding(.top, 20)
        .padding(.bottom, 16)
        .frame(width: 260)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(LinearGradient(
                    colors: scheme == .dark
                        ? [HoldsPalette.rgb(56, 57, 62), HoldsPalette.rgb(44, 45, 49)]
                        : [HoldsPalette.rgb(252, 252, 253), HoldsPalette.rgb(243, 243, 246)],
                    startPoint: .top, endPoint: .bottom))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(scheme == .dark ? 0.14 : 0.9), lineWidth: 0.5)
                .mask(LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .center))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.black.opacity(scheme == .dark ? 0.5 : 0.12), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(scheme == .dark ? 0.45 : 0.22), radius: 20, y: 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Quit Holds?")
    }
}
