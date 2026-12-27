import CalendarBridge
import HoldsUI
import SwiftUI
import SyncCore

/// The small icon in the window's top right corner. Its meaning is spelled
/// out on hover.
struct StatusIcon: View {
    enum Kind: Equatable {
        case upToDate(String)
        case updating
        case problem(String)
        case paused
        /// With what is left to do.
        case setUp(String)
        case offline

        var isSetUp: Bool {
            if case .setUp = self { return true }
            return false
        }
    }

    let state: Kind
    /// Our own hover card, for the menu bar window where the system tooltip
    /// does not show. In the big window's toolbar the system tooltip is used.
    var customTooltip = true

    var body: some View {
        Group {
            switch state {
            case .upToDate:
                ZStack {
                    Circle().fill(
                        LinearGradient(
                            colors: [HoldsPalette.rgb(111, 191, 142), HoldsPalette.rgb(78, 158, 110)],
                            startPoint: .top, endPoint: .bottom))
                    Circle().stroke(Color.black.opacity(0.25), lineWidth: 0.5)
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .heavy))
                        .foregroundStyle(.white)
                }
                .frame(width: 18, height: 18)
            case .updating:
                SpinningArrows()
            case .problem:
                Image(systemName: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, HoldsPalette.rgb(229, 90, 82))
                    .font(.system(size: 15))
            case .offline:
                ZStack {
                    Circle().fill(
                        LinearGradient(
                            colors: [HoldsPalette.rgb(142, 142, 152), HoldsPalette.rgb(110, 110, 120)],
                            startPoint: .top, endPoint: .bottom))
                    Image(systemName: "wifi.slash")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                }
                .frame(width: 18, height: 18)
            case .paused:
                Image(systemName: "pause.circle.fill")
                    .foregroundStyle(.secondary)
                    .font(.system(size: 17))
            case .setUp:
                Image(systemName: "gearshape.fill")
                    .foregroundStyle(HoldsPalette.rgb(217, 140, 70))
                    .font(.system(size: 15))
            }
        }
        .frame(width: 20, height: 20)
        .holdsTooltip(customTooltip ? helpText : "")
        .accessibilityLabel(helpText)
    }

    private var helpText: String { Self.text(for: state) }

    static func text(for state: Kind) -> String {
        switch state {
        case .upToDate(let detail): return "Up to date. \(detail)"
        case .updating: return "Updating…"
        case .problem(let message): return message
        case .paused: return "Paused"
        case .setUp(let hint): return hint
        case .offline: return OfflineText.line
        }
    }
}

/// "You’re offline…" after Sync now, in the menu bar window and over the big one.
struct OfflineNote: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "wifi.slash")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(OfflineText.line)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}

private struct SpinningArrows: View {
    @State private var turning = false

    var body: some View {
        Image(systemName: "arrow.triangle.2.circlepath")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.secondary)
            .rotationEffect(.degrees(turning ? 360 : 0))
            .animation(.linear(duration: 1).repeatForever(autoreverses: false), value: turning)
            .onAppear { turning = true }
    }
}

/// System tooltips (.help) do not appear in a menu bar window, so Holds draws
/// its own, after a short pause like a normal tooltip.
struct HoverTooltip: ViewModifier {
    let text: String
    @State private var hovering = false
    @State private var showTip = false

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onHover { inside in
                hovering = inside
                if inside {
                    Task {
                        try? await Task.sleep(nanoseconds: 400_000_000)
                        if hovering {
                            withAnimation(.easeOut(duration: 0.16)) { showTip = true }
                        }
                    }
                } else {
                    withAnimation(.easeIn(duration: 0.1)) { showTip = false }
                }
            }
            .overlay(alignment: .topTrailing) {
                if showTip && !text.isEmpty {
                    Tooltip(text: text)
                        .offset(y: 26)
                        .allowsHitTesting(false)
                        .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .topTrailing)))
                }
            }
    }
}

extension View {
    func holdsTooltip(_ text: String) -> some View {
        modifier(HoverTooltip(text: text))
    }
}

/// A tooltip drawn like the system one: a solid, slightly tinted card with a
/// hairline border. A see-through material is avoided on purpose: inside the
/// already translucent menu bar window it shows blurred bits of whatever is
/// behind the window.
private struct Tooltip: View {
    let text: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(scheme == .dark ? Color(white: 0.92) : Color(white: 0.12))
            .multilineTextAlignment(.leading)
            .frame(maxWidth: 290, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(scheme == .dark ? Color(white: 0.20) : Color(white: 0.96))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .stroke(scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.14), lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(scheme == .dark ? 0.35 : 0.15), radius: 4, y: 1.5)
            .fixedSize()
    }
}

extension AppModel {
    /// What the status icon shows, the same in the menu bar and the big window.
    var statusKind: StatusIcon.Kind {
        guard access == .granted else { return .problem("No access to calendars") }
        // Still "set up" while the sync only clears a removed calendar (6V.1).
        guard isConfigured, let engine else { return .setUp("Finish setup in Settings") }
        if blocksWait {
            return .setUp(setupStep == .addBlocks ? SetupStep.waitingHint(plans: plansToBlock) : "Finish setup in Settings")
        }
        if engine.isPaused { return .paused }
        if isCutOff { return .problem(WorkAccountText.cutOffTitle) }
        if connection.isOffline { return .offline }
        if engine.isPassing { return .updating }
        if let error = engine.lastError { return .problem(error) }
        if let count = engine.heldBackDeletes {
            return .problem("Held back \(count) deletions. That many at once looks like a mistake.")
        }
        guard let last = engine.lastPassAt else { return .upToDate("Not checked yet") }
        return .upToDate("Last checked at " + ClockText.time(last))
    }
}
