import AppKit
import SwiftUI

/// The menu bar icon: a sticky note with today's date and a folded corner,
/// drawn as a template image so macOS tints it for light, dark and highlighted bars.
enum MenuBarDateIcon {

    @MainActor
    static func image(day: Int) -> NSImage {
        let note = ZStack(alignment: .topLeading) {
            StickyNote(fold: 4.5)
                .stroke(Color.black, style: StrokeStyle(lineWidth: 1.25, lineJoin: .round))
            Fold(size: 4.5)
                .fill(Color.black)
            Text("\(day)")
                .font(.system(size: 9, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(Color.black)
                .frame(width: 15, height: 12, alignment: .center)
                .offset(x: -0.5, y: 0.5)
        }
        .frame(width: 15, height: 15)
        .padding(1)

        let renderer = ImageRenderer(content: note)
        renderer.scale = 2
        let image = renderer.nsImage ?? NSImage(systemSymbolName: "note.text", accessibilityDescription: nil) ?? NSImage()
        image.isTemplate = true
        image.accessibilityDescription = "Holds, \(day)"
        return image
    }
}

/// A square note whose bottom right corner is folded over.
private struct StickyNote: Shape {
    let fold: CGFloat

    func path(in rect: CGRect) -> Path {
        let r: CGFloat = 2
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + r), control: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - fold))
        path.addLine(to: CGPoint(x: rect.maxX - fold, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - r), control: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

/// The folded-over flap in the bottom right corner.
private struct Fold: Shape {
    let size: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.maxX, y: rect.maxY - size))
        path.addLine(to: CGPoint(x: rect.maxX - size, y: rect.maxY - size))
        path.addLine(to: CGPoint(x: rect.maxX - size, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
