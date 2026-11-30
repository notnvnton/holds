import HoldsUI
import SwiftUI
import SyncCore

/// The iPhone look: frosted, matte surfaces over a dark background with soft
/// colour in it, as the Mac window blurs the wallpaper behind it.
/// One spacing scale for every screen.
/// A card is a stack of bands. Every band has the same left and right inset,
/// and its text sits exactly in the middle of the band: the same space above
/// as below. The card itself adds no space at the top or bottom.
enum Space {
    /// Between the blocks of a screen: header, cards, notes.
    static let section: CGFloat = 24
    /// From the edge of a card to its text, left and right, in every band.
    static let card: CGFloat = 20
    /// Screen margin on the left and right.
    static let screen: CGFloat = 22
    /// Above and below the label band at the top of a card.
    static let labelBand: CGFloat = 12
    /// Above and below a row with a title and a subtitle.
    static let rowBand: CGFloat = 12
    /// Height of a row with one line: a switch, a value, a text field.
    static let rowHeight: CGFloat = 52
    /// Above and below the note band at the bottom of a card.
    static let noteBand: CGFloat = 14
}

/// Build 6D, mockup "iPhone v2 · Light theme" (S6dLight, "ok" Anton
/// 2026-11-28 13:13): Holds follows the iPhone's appearance, as the Mac
/// does, with no switch of its own. Every colour below is the approved dark
/// one, with its light twin from the Mac's light look. Greys for text are
/// darker in light than the same alpha would give, so they keep a contrast
/// of 4.5:1 on the light background [estimate: worked out by hand, check with
/// Accessibility Inspector].
enum Tone {
    static let base = HoldsPalette.adaptive(dark: HoldsPalette.rgb(22, 23, 27), light: HoldsPalette.rgb(246, 247, 249))
    /// The background colour at the bottom of the screen, under the button.
    static let bottom = HoldsPalette.adaptive(dark: HoldsPalette.rgb(20, 21, 24), light: HoldsPalette.rgb(232, 234, 238))
    /// Checks, rings and small marks.
    static let sage = HoldsPalette.adaptive(dark: HoldsPalette.rgb(125, 189, 175), light: HoldsPalette.rgb(63, 133, 119))
    /// Text links and the Done buttons.
    static let link = HoldsPalette.adaptive(dark: HoldsPalette.rgb(143, 211, 196), light: HoldsPalette.rgb(47, 111, 99))
    static let onSage = HoldsPalette.rgb(232, 245, 241)
    static let ok = HoldsPalette.rgb(111, 191, 142)
    static let toggle = HoldsPalette.rgb(104, 156, 144)
}

/// Text and thin lines that follow the appearance (build 6D).
enum Ink {
    static let primary = HoldsPalette.adaptive(dark: .white, light: HoldsPalette.rgb(28, 28, 30))
    static let secondary = HoldsPalette.adaptive(dark: HoldsPalette.rgb(235, 235, 245, 0.62),
                                                 light: HoldsPalette.rgb(60, 60, 67, 0.72))
    static let tertiary = HoldsPalette.adaptive(dark: HoldsPalette.rgb(235, 235, 245, 0.34),
                                                light: HoldsPalette.rgb(60, 60, 67, 0.5))
    /// The lines between the bands of a card.
    static let hairline = HoldsPalette.adaptive(dark: Color.white.opacity(0.09), light: Color.black.opacity(0.09))

    /// A raised surface on the background: a pressed segment, the Today
    /// capsule, a choice. Dark: white at this alpha. Light: almost white, so
    /// it stands up from the grey background as on the Mac.
    static func glass(_ alpha: Double) -> Color {
        HoldsPalette.adaptive(dark: Color.white.opacity(alpha), light: Color.white.opacity(min(0.55 + alpha * 3, 1)))
    }

    /// A thin edge or a faint tint. Dark: white at this alpha. Light: black
    /// at a little more than half of it.
    static func veil(_ alpha: Double) -> Color {
        HoldsPalette.adaptive(dark: Color.white.opacity(alpha), light: Color.black.opacity(alpha * 0.6))
    }
}

/// The background from the approved mockup: a dark gradient with a faint
/// sage tint at the top left and a faint lavender tint at the bottom right.
/// Light (build 6D): the same tints on a light grey.
struct HoldsBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        ZStack {
            LinearGradient(colors: dark ? [HoldsPalette.rgb(29, 30, 34), HoldsPalette.rgb(19, 20, 23)]
                                        : [HoldsPalette.rgb(246, 247, 249), HoldsPalette.rgb(232, 234, 238)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [dark ? HoldsPalette.rgb(111, 168, 153, 0.14) : HoldsPalette.rgb(94, 156, 145, 0.16), .clear],
                           center: UnitPoint(x: 0.15, y: 0), startRadius: 0, endRadius: 460)
            RadialGradient(colors: [dark ? HoldsPalette.rgb(132, 150, 204, 0.10) : HoldsPalette.rgb(120, 138, 194, 0.14), .clear],
                           center: UnitPoint(x: 1, y: 1), startRadius: 0, endRadius: 420)
        }
        .ignoresSafeArea()
    }
}

/// A frosted card: system blur, a faint light sheen from the top, a hairline
/// edge that fades downwards, and a soft shadow.
struct GlassFill: View {
    var radius: CGFloat = 24
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if scheme == .dark {
            shape
                .fill(.ultraThinMaterial)
                .overlay(shape.fill(LinearGradient(colors: [Color.white.opacity(0.07), Color.white.opacity(0.015)],
                                                   startPoint: .top, endPoint: .bottom)))
                .overlay(shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0.03)],
                                                           startPoint: .top, endPoint: .bottom), lineWidth: 0.6))
                .shadow(color: .black.opacity(radius > 0 ? 0.22 : 0), radius: 18, y: 8)
        } else {
            // Light: a matte white card with a hairline and a soft shadow,
            // as in the mockup S6dLight.
            shape
                .fill(.ultraThinMaterial)
                .overlay(shape.fill(LinearGradient(colors: [Color.white.opacity(0.92), Color.white.opacity(0.78)],
                                                   startPoint: .top, endPoint: .bottom)))
                .overlay(shape.strokeBorder(Color.black.opacity(0.07), lineWidth: 0.5))
                .shadow(color: HoldsPalette.rgb(30, 40, 60, radius > 0 ? 0.08 : 0), radius: 12, y: 6)
        }
    }
}

extension View {
    func glassCard(radius: CGFloat = 24) -> some View {
        background(GlassFill(radius: radius))
    }
}

/// The main button in the mockup colours, but opaque, so nothing scrolls
/// through it. Pressing lightens it and lets it give a little; releasing
/// springs back softly.
struct SagePrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        configuration.label
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(Tone.onSage)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background {
                shape.fill(LinearGradient(colors: [HoldsPalette.rgb(69, 97, 93), HoldsPalette.rgb(48, 68, 66)],
                                          startPoint: .top, endPoint: .bottom))
                    .overlay(shape.fill(Color.white.opacity(pressed ? 0.10 : 0)))
                    .overlay(shape.strokeBorder(LinearGradient(
                        colors: [HoldsPalette.rgb(170, 220, 208, pressed ? 0.55 : 0.38), HoldsPalette.rgb(125, 189, 175, 0.08)],
                        startPoint: .top, endPoint: .bottom), lineWidth: 0.7))
            }
            .scaleEffect(pressed ? 0.975 : 1)
            .saturation(isEnabled ? 1 : 0.3)
            .opacity(isEnabled ? 1 : 0.55)
            .animation(pressed ? .easeOut(duration: 0.12) : .spring(response: 0.38, dampingFraction: 0.72), value: pressed)
            .contentShape(Rectangle())
    }
}

/// The app mark: the diagonal stroke from the app icon, sage to lavender,
/// on a small dark tile.
struct HoldsMark: View {
    var size: CGFloat = 40

    var body: some View {
        let s = size / 1024
        let stroke = Path { path in
            path.move(to: CGPoint(x: 323.1 * s, y: 857.4 * s))
            path.addLine(to: CGPoint(x: 700.9 * s, y: 166.4 * s))
        }
        let gradient = LinearGradient(colors: [HoldsPalette.rgb(94, 156, 145), HoldsPalette.rgb(115, 136, 196)],
                                      startPoint: .bottomLeading, endPoint: .topTrailing)
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                .fill(LinearGradient(colors: [HoldsPalette.rgb(36, 37, 42), HoldsPalette.rgb(16, 16, 19)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6))
            stroke
                .stroke(gradient, style: StrokeStyle(lineWidth: 60 * s, lineCap: .round))
                .blur(radius: size * 0.08)
                .opacity(0.7)
            stroke
                .stroke(gradient, style: StrokeStyle(lineWidth: 60 * s, lineCap: .round))
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
        .accessibilityLabel("Holds")
    }
}

/// A row that is ticked or not: a calendar in a list.
struct CheckRow: View {
    let title: String
    let subtitle: String?
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 17))
                        .foregroundStyle(.primary)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "checkmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Tone.sage)
                    .opacity(isOn ? 1 : 0)
                    .scaleEffect(isOn ? 1 : 0.6)
            }
            // One-line rows come out at Space.rowHeight, two-line rows at
            // their text plus Space.rowBand above and below.
            .frame(minHeight: Space.rowHeight - 2 * Space.rowBand)
            .padding(.horizontal, Space.card)
            .padding(.vertical, Space.rowBand)
            .contentShape(Rectangle())
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isOn)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A thin line between bands inside a card, inset on both sides like the text.
struct RowDivider: View {
    var body: some View {
        Rectangle().fill(Ink.hairline).frame(height: 0.5).padding(.horizontal, Space.card)
    }
}

/// The calendar rows of a card. The card around them is a GroupCard.
struct CalendarChecklist: View {
    let calendars: [PhoneCalendar]
    let isOn: (PhoneCalendar) -> Bool
    let toggle: (PhoneCalendar) -> Void

    var body: some View {
        ForEach(Array(calendars.enumerated()), id: \.element.id) { index, calendar in
            if index > 0 { RowDivider() }
            CheckRow(title: calendar.title, subtitle: calendar.account, isOn: isOn(calendar)) {
                toggle(calendar)
            }
        }
    }
}

/// One card for one group: its label as the first band, its rows, and its
/// note as the last band. Label, rows and note share one left edge.
struct GroupCard<Content: View>: View {
    var label: String? = nil
    var note: String? = nil
    var noteColor: Color? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let label {
                CardLabel(text: label)
                RowDivider()
            }
            content()
            if let note {
                RowDivider()
                CardNote(text: note, color: noteColor)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }
}

/// The label band at the top of a card.
struct CardLabel: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 12, weight: .medium))
            .tracking(0.4)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Space.card)
            .padding(.vertical, Space.labelBand)
    }
}

/// The note band at the bottom of a card.
struct CardNote: View {
    let text: String
    var color: Color? = nil

    var body: some View {
        Text(text)
            .font(.system(size: 13))
            .lineSpacing(2)
            .foregroundStyle(color.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Space.card)
            .padding(.vertical, Space.noteBand)
    }
}

/// A small event card for the onboarding pairs: what you see, and what
/// colleagues see in the work calendar.
struct PairCard: View {
    let title: String
    let detail: String
    var colleague = false
    var locked = false
    /// Smaller text and height, for two cards side by side in half a card.
    var compact = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let tint = colleague ? HoldsPalette.muted(scheme) : HoldsPalette.hold(scheme)
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 2)
                .fill(tint.bar)
                .frame(width: 3.5)
                .padding(.vertical, 4)
                .padding(.leading, 4)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    if locked {
                        Image(systemName: "lock.fill").font(.system(size: compact ? 9 : 10.5))
                    }
                    Text(title)
                        .font(.system(size: compact ? 12.5 : 14.5, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(tint.title)
                Text(detail)
                    .font(.system(size: compact ? 11 : 12))
                    .foregroundStyle(tint.detail)
                    .lineLimit(1)
            }
            .padding(.leading, compact ? 6 : 8)
            .padding(.vertical, 6)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: compact ? 44 : 50)
        .background(LinearGradient(colors: [tint.top, tint.bottom], startPoint: .top, endPoint: .bottom), in: shape)
        .overlay(shape.strokeBorder(Ink.veil(0.06), lineWidth: 0.5))
    }

    /// "Mon 18:00 to 19:30"
    static func span(_ interval: Interval) -> String {
        let day = interval.start.formatted(.dateTime.weekday(.abbreviated))
        return "\(day) \(ClockText.range(interval.start, interval.end))"
    }
}

/// Fades content out under the status bar, so scrolled text never sits
/// behind the clock.
/// Places content a little above the middle: of the free height, a third
/// goes above it and two thirds below.
extension VerticalAlignment {
    private enum UpperThird: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat { context.height / 3 }
    }
    static let upperThird = VerticalAlignment(UpperThird.self)
}

struct TopFade: View {
    var body: some View {
        LinearGradient(colors: [Tone.base, Tone.base.opacity(0.85), Tone.base.opacity(0)],
                       startPoint: .top, endPoint: .bottom)
            .frame(height: 28)
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)
    }
}
