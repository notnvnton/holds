import AppKit
import SwiftUI

/// The menu bar icon: a small calendar page with today's date, drawn as a
/// template image so macOS tints it for light, dark and highlighted bars.
enum MenuBarDateIcon {

    @MainActor
    static func image(day: Int) -> NSImage {
        let page = ZStack {
            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                .stroke(Color.black, lineWidth: 1.3)
            VStack(spacing: 0) {
                Rectangle()
                    .fill(Color.black)
                    .frame(height: 3.5)
                Text("\(day)")
                    .font(.system(size: 9.5, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(Color.black)
                    .frame(maxHeight: .infinity)
            }
            .clipShape(RoundedRectangle(cornerRadius: 3.5, style: .continuous))
        }
        .frame(width: 17, height: 15)
        .padding(.vertical, 0.5)

        let renderer = ImageRenderer(content: page)
        renderer.scale = 2
        let image = renderer.nsImage ?? NSImage(systemSymbolName: "calendar", accessibilityDescription: nil) ?? NSImage()
        image.isTemplate = true
        image.accessibilityDescription = "Holds, \(day)"
        return image
    }
}
