import SwiftUI

/// The close button of a sheet that only shows something (build 6L, Anton
/// 2026-11-29 12:05: "Done" at the top next to "Mark as done" read as if it
/// also marked the reminder done). As in Calendar and Reminders on iOS 26:
/// the system close button, an X in a glass circle (`ButtonRole.close`).
/// Before iOS 26 the same X drawn with the symbol.
struct SheetCloseButton: View {
    let action: () -> Void

    var body: some View {
        if #available(iOS 26.0, *) {
            Button(role: .close, action: action)
        } else {
            Button("Close", systemImage: "xmark", action: action)
                .labelStyle(.iconOnly)
                .tint(Tone.link)
        }
    }
}
