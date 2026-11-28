import SwiftUI

/// Build 6D.2, Anton 2026-11-28 14:21 ("glow ... куда-то вверх уехал"): the
/// circle of a reminder drawn as a shape, not as the SF Symbol. The symbol's
/// ring sat 0.35 pt below the centre of its frame (screenshot 14:19, measured:
/// ring centre 151.25 px, glow and row centre 150.5 px at 2x), so a glow on
/// the frame's centre looked shifted up. A shape's centre is the frame's
/// centre, on Mac and iPhone alike. Ticked: a filled circle with a drawn check.
public struct TickCircle: View {
    let done: Bool
    /// The circle's diameter: the same as the symbol's font size it replaces.
    let size: CGFloat
    let ring: Color
    let fill: Color
    let check: Color

    public init(done: Bool, size: CGFloat, ring: Color, fill: Color, check: Color) {
        self.done = done
        self.size = size
        self.ring = ring
        self.fill = fill
        self.check = check
    }

    public var body: some View {
        ZStack {
            Circle()
                .strokeBorder(ring, lineWidth: max(1, size * 0.1))
                .opacity(done ? 0 : 1)
            Circle()
                .fill(fill)
                .scaleEffect(done ? 1 : 0.6)
                .opacity(done ? 1 : 0)
            TickCheck()
                .trim(from: 0, to: done ? 1 : 0)
                .stroke(check, style: StrokeStyle(lineWidth: max(1.2, size * 0.13), lineCap: .round, lineJoin: .round))
        }
        .frame(width: size, height: size)
        .animation(.easeOut(duration: 0.15), value: done)
        .accessibilityHidden(true)
    }
}

/// The check inside a ticked circle, in the circle's own square.
struct TickCheck: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.29, y: rect.minY + rect.height * 0.52))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.44, y: rect.minY + rect.height * 0.67))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.72, y: rect.minY + rect.height * 0.36))
        return path
    }
}
