import AppKit
import HoldsUI
import SwiftUI

/// Today's date on Holds' Dock icon, like Apple Calendar. Only possible while
/// Holds runs with a place in the Dock; otherwise the Dock shows the static
/// icon (the stroke only) from the app bundle.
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
        let leadingZero = UserDefaults.standard.bool(forKey: "dayLeadingZero")
        let view = NSHostingView(rootView: DockDateIcon(date: Date(), dark: dark, leadingZero: leadingZero))
        view.frame = NSRect(origin: .zero, size: size)
        tile.contentView = view
        tile.display()
    }
}

/// The app icon with today's date: one diagonal stroke that fades from sage
/// (personal) to lavender (work), with the day of the month above it and the
/// two-letter weekday below it. Only the stroke carries colour; the text is
/// white on dark and black on light so it reads at Dock size (variant D).
/// Drawn on the 1024-point macOS icon grid and scaled to the Dock tile.
/// Also used in the quit popup, so both show the same icon.
struct DockDateIcon: View {
    let date: Date
    let dark: Bool
    /// "05" instead of "5", a setting.
    var leadingZero = false

    private func rgb(_ hex: UInt32) -> Color {
        HoldsPalette.rgb(Double(hex >> 16 & 0xFF), Double(hex >> 8 & 0xFF), Double(hex & 0xFF))
    }

    // The stroke, from bottom left to top right (approved: variant F with D's glow).
    private let from = CGPoint(x: 360, y: 790)
    private let to = CGPoint(x: 664, y: 234)

    private var ink: Color { dark ? .white : rgb(0x1D1D1F) }

    private var dayString: String {
        date.formatted(.dateTime.day(leadingZero ? .twoDigits : .defaultDigits))
    }
    private var weekdayString: String { date.formatted(.dateTime.weekday(.short)) }

    // Sizes on the 1024 grid.
    private static let daySize: CGFloat = 270, dayKern: CGFloat = -4
    private static let weekdaySize: CGFloat = 210, weekdayKern: CGFloat = 2

    var body: some View {
        GeometryReader { geometry in
            let s = geometry.size.width / 1024
            let stroke = Path { path in
                path.move(to: CGPoint(x: from.x * s, y: from.y * s))
                path.addLine(to: CGPoint(x: to.x * s, y: to.y * s))
            }
            // The app's own colours, the same as the bars on plans and meetings
            // in the day grid, so the icon and the app match exactly.
            let scheme: ColorScheme = dark ? .dark : .light
            let personal = HoldsPalette.hold(scheme).bar
            let work = HoldsPalette.work(scheme).bar
            let gradient = LinearGradient(
                colors: [personal, work],
                startPoint: UnitPoint(x: from.x / 1024, y: from.y / 1024),
                endPoint: UnitPoint(x: to.x / 1024, y: to.y / 1024))
            ZStack(alignment: .topLeading) {
                // Background, on the standard grid: 824 of 1024 points.
                RoundedRectangle(cornerRadius: 185 * s, style: .continuous)
                    .fill(LinearGradient(
                        // Dark: near black, so the stroke's glow stands out.
                        colors: dark ? [rgb(0x1C1D21), rgb(0x0A0A0C)] : [rgb(0xFFFFFF), rgb(0xE9EBF0)],
                        startPoint: .top, endPoint: .bottom))
                    .overlay(
                        RoundedRectangle(cornerRadius: 185 * s, style: .continuous)
                            .fill(RadialGradient(
                                colors: [Color.white.opacity(dark ? 0.08 : 0.6), .clear],
                                center: UnitPoint(x: 0.3, y: 0.1), startRadius: 0, endRadius: 780 * s))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 185 * s, style: .continuous)
                            .stroke(dark ? Color.white.opacity(0.08) : Color.black.opacity(0.07), lineWidth: 3 * s)
                    )
                    .frame(width: 824 * s, height: 824 * s)
                    .shadow(color: .black.opacity(dark ? 0.45 : 0.16), radius: 14 * s, y: 10 * s)
                    .offset(x: 100 * s, y: 100 * s)

                // A soft glow under the stroke, then the stroke itself.
                stroke
                    .stroke(gradient, style: StrokeStyle(lineWidth: 46 * s, lineCap: .round))
                    .blur(radius: 26 * s)
                    .opacity(0.9)
                stroke
                    .stroke(gradient, style: StrokeStyle(lineWidth: 46 * s, lineCap: .round))

                // Day of the month, top left, and the weekday, bottom right.
                // Both are centred on fixed points, so every date sits the same way.
                Text(verbatim: dayString)
                    .font(.system(size: Self.daySize * s, weight: .bold))
                    .tracking(Self.dayKern * s)
                    .monospacedDigit()
                    .fixedSize()
                    .foregroundStyle(ink)
                    .position(x: 330 * s, y: 385 * s)

                Text(verbatim: weekdayString)
                    .font(.system(size: Self.weekdaySize * s, weight: .bold))
                    .tracking(Self.weekdayKern * s)
                    .fixedSize()
                    .foregroundStyle(ink)
                    .position(x: 691 * s, y: 656 * s)
            }
        }
    }
}

/// Every weekday and both one- and two-digit days, in both themes, drawn with
/// the real system font. Open DockIcon.swift in Xcode and show the canvas
/// (Editor > Canvas) to check the icon without waiting for another date.
#Preview("Dock icon, other dates") {
    let calendar = Calendar.current
    // 1 to 7 December 2026 cover all seven weekdays with one-digit days.
    let days = [1, 2, 3, 4, 5, 6, 7, 11, 18, 28, 31]
    let dates = days.compactMap { calendar.date(from: DateComponents(year: 2026, month: 12, day: $0)) }
    return VStack(spacing: 12) {
        // Dark, light, and dark with the leading zero ("05").
        ForEach(0..<3, id: \.self) { row in
            let dark = row != 1
            let zero = row == 2
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(96)), count: 6), spacing: 8) {
                ForEach(dates, id: \.self) { date in
                    DockDateIcon(date: date, dark: dark, leadingZero: zero).frame(width: 96, height: 96)
                }
            }
            .padding(12)
            .background(dark ? Color(white: 0.12) : Color(white: 0.92))
        }
    }
    .padding()
}
