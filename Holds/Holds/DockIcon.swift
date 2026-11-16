import AppKit
import HoldsUI
import SwiftUI

/// Today's date on Holds' Dock icon, like Apple Calendar. Only possible while
/// Holds runs with a place in the Dock; otherwise the Dock shows the static
/// icon with the lock from the app bundle.
@MainActor
enum DockIcon {
    /// Redraws when the system switches between light and dark.
    private static var appearanceObserver: NSKeyValueObservation?

    static func showToday() {
        if appearanceObserver == nil {
            appearanceObserver = NSApp.observe(\.effectiveAppearance) { _, _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { showToday() } }
            }
        }
        let tile = NSApp.dockTile
        let size = tile.size.width > 0 ? tile.size : NSSize(width: 128, height: 128)
        // The Dock tile is not inside a window, so it does not learn the
        // system appearance by itself; it is passed in.
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let view = NSHostingView(rootView: DockDateIcon(date: Date(), dark: dark))
        view.frame = NSRect(origin: .zero, size: size)
        tile.contentView = view
        tile.display()
    }
}

/// The app icon's two cards with today's date: the day of the month on the
/// sage card in front (personal time), the two-letter weekday on the
/// lavender card behind (work). Drawn on a 1024-point grid that fills the
/// tile like macOS 26 icons do, and scaled to the Dock tile.
private struct DockDateIcon: View {
    let date: Date
    let dark: Bool

    // Two equal cards, offset by the same amount across and down, centred.
    private let card: CGFloat = 520
    private let shift: CGFloat = 272
    private var margin: CGFloat { (1024 - card - shift) / 2 }

    private func rgb(_ hex: UInt32) -> Color {
        HoldsPalette.rgb(Double(hex >> 16 & 0xFF), Double(hex >> 8 & 0xFF), Double(hex & 0xFF))
    }

    var body: some View {
        GeometryReader { geometry in
            let s = geometry.size.width / 1024
            let radius = 123 * s
            ZStack(alignment: .topLeading) {
                // Background.
                RoundedRectangle(cornerRadius: 212 * s, style: .continuous)
                    .fill(LinearGradient(
                        colors: dark ? [rgb(0x3B3F4B), rgb(0x23262E)] : [rgb(0xFCFCFD), rgb(0xE6E8EE)],
                        startPoint: .top, endPoint: .bottom))
                    .overlay(
                        RoundedRectangle(cornerRadius: 212 * s, style: .continuous)
                            .fill(RadialGradient(
                                colors: [Color.white.opacity(dark ? 0.09 : 0.55), .clear],
                                center: UnitPoint(x: 0.28, y: 0.1), startRadius: 0, endRadius: 900 * s))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 212 * s, style: .continuous)
                            .stroke(dark ? Color.white.opacity(0.08) : Color.black.opacity(0.07), lineWidth: 3 * s)
                    )
                    .frame(width: 944 * s, height: 944 * s)
                    .shadow(color: .black.opacity(dark ? 0.45 : 0.16), radius: 14 * s, y: 10 * s)
                    .offset(x: 40 * s, y: 40 * s)

                // Work, behind: the weekday in two letters, in the part that shows.
                cardShape(radius: radius,
                          colors: dark ? [rgb(0xA2AEDD), rgb(0x7383BC)] : [rgb(0xB6C0EA), rgb(0x8D9CD3)], s: s)
                    .opacity(dark ? 0.92 : 0.9)
                    .overlay(alignment: .top) {
                        Text(date, format: .dateTime.weekday(.short))
                            .font(.system(size: 192 * s, weight: .bold))
                            .tracking(4 * s)
                            .foregroundStyle(.white.opacity(0.96))
                            .frame(height: shift * s)
                    }
                    .frame(width: card * s, height: card * s)
                    .offset(x: (margin + shift) * s, y: margin * s)

                // Personal, in front: the day of the month.
                cardShape(radius: radius,
                          colors: dark ? [rgb(0x92C6B9), rgb(0x5C9386)] : [rgb(0xA6D5CA), rgb(0x6CA497)], s: s)
                    // A soft shadow in the card's own green, not black.
                    .shadow(color: (dark ? rgb(0x0E1A17) : rgb(0x3E6E63)).opacity(dark ? 0.45 : 0.22),
                            radius: 26 * s, y: 14 * s)
                    .overlay {
                        Text(date, format: .dateTime.day())
                            .font(.system(size: 280 * s, weight: .semibold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .foregroundStyle(.white)
                    }
                    .frame(width: card * s, height: card * s)
                    .offset(x: margin * s, y: (margin + shift) * s)
            }
        }
    }

    /// A card with a soft light catching its top edge.
    private func cardShape(radius: CGFloat, colors: [Color], s: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(LinearGradient(
                        stops: [.init(color: .white.opacity(dark ? 0.28 : 0.45), location: 0),
                                .init(color: .clear, location: 0.22)],
                        startPoint: .top, endPoint: .bottom))
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(LinearGradient(
                        stops: [.init(color: .white.opacity(dark ? 0.22 : 0.45), location: 0),
                                .init(color: .clear, location: 0.35)],
                        startPoint: .top, endPoint: .bottom), lineWidth: 3 * s)
            )
    }
}
