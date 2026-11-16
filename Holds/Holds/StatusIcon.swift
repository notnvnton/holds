import SwiftUI

/// The small icon in the window's top right corner. Its meaning is spelled
/// out on hover.
struct StatusIcon: View {
    enum Kind: Equatable {
        case upToDate(String)
        case updating
        case problem(String)
        case paused
        case setUp
    }

    let state: Kind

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
        .help(helpText)
        .accessibilityLabel(helpText)
    }

    private var helpText: String {
        switch state {
        case .upToDate(let detail): return "Up to date. \(detail)"
        case .updating: return "Updating…"
        case .problem(let message): return message
        case .paused: return "Paused"
        case .setUp: return "Set up in Settings"
        }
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
