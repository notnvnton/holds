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
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        TimelineView(.animation) { context in
            let remaining = max(move.deadline.timeIntervalSince(context.date), 0)
            let seconds = Int(remaining.rounded(.up))
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(move.title) moves to \(move.newStart.formatted(date: .omitted, time: .shortened))")
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                    Text(move.futureEvents
                         ? "This and every later one, in \(seconds) s"
                         : "In \(seconds) \(seconds == 1 ? "second" : "seconds")")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Button(action: onUndo) {
                    ZStack {
                        Circle()
                            .stroke(Color.primary.opacity(0.15), lineWidth: 2.5)
                        Circle()
                            .trim(from: 0, to: CGFloat(remaining / AppModel.undoSeconds))
                            .stroke(HoldsPalette.hold(scheme).bar, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Undo, \(seconds) seconds left")
            }
            .padding(.leading, 11)
            .padding(.trailing, 5)
            .padding(.vertical, 5)
            .background(
                Capsule().fill(scheme == .dark ? Color(white: 0.20) : Color(white: 0.97))
            )
            .overlay(Capsule().stroke(Color.primary.opacity(0.14), lineWidth: 0.5))
            .shadow(color: .black.opacity(scheme == .dark ? 0.4 : 0.18), radius: 8, y: 3)
        }
    }
}

/// Asked when a repeating plan is dropped somewhere new.
struct SeriesCard: View {
    let question: SeriesQuestion
    let onAnswer: (Bool?) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let time = question.newStart.formatted(date: .omitted, time: .shortened)
        let day = question.info.occurrenceStart.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(question.title) repeats")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text("Move to \(time) only on \(day), or on this day and every later one?")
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
            RoundedRectangle(cornerRadius: 10)
                .fill(scheme == .dark ? HoldsPalette.rgb(44, 45, 49) : HoldsPalette.rgb(250, 250, 251))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(scheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.12), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(scheme == .dark ? 0.45 : 0.2), radius: 16, y: 6)
    }
}

/// Matte buttons in the spirit of macOS: a faint top-to-bottom gradient, a
/// hairline edge and a soft shadow. The prominent one uses the Holds sage.
struct HoldsButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        HoldsButtonBody(configuration: configuration, prominent: prominent)
    }
}

private struct HoldsButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let prominent: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let colors: [Color] = prominent
            ? [HoldsPalette.rgb(110, 166, 152), HoldsPalette.rgb(84, 140, 127)]
            : (scheme == .dark
                ? [Color.white.opacity(0.16), Color.white.opacity(0.10)]
                : [Color.white, HoldsPalette.rgb(244, 244, 246)])
        configuration.label
            .font(.system(size: 12.5, weight: prominent ? .semibold : .regular))
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .frame(maxWidth: .infinity, minHeight: 26)
            .background(
                LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom),
                in: RoundedRectangle(cornerRadius: 6)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.black.opacity(scheme == .dark ? 0.45 : 0.14), lineWidth: 0.5)
            )
            .overlay(alignment: .top) {
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.white.opacity(prominent || scheme == .dark ? 0.18 : 0), lineWidth: 0.5)
                    .mask(LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .center))
            }
            .shadow(color: .black.opacity(0.18), radius: 0.8, y: 0.5)
            .brightness(configuration.isPressed ? -0.06 : 0)
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(RoundedRectangle(cornerRadius: 6))
    }
}
