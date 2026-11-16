import AppKit
import SwiftUI

/// Owns the big window. While it is open Holds is a regular app, with a Dock
/// icon, Cmd+Tab and its menu at the top of the screen. When it closes, Holds
/// goes back to living in the menu bar only.
///
/// Why the Dock icon: a menu-bar-only app is not reliably brought to the
/// front, so its window can open behind other apps (checked on Fable,
/// 2026-11-18, Apple forum thread 836619).
@MainActor
final class CalendarWindowController: NSObject, NSWindowDelegate {
    static let shared = CalendarWindowController()

    private var window: NSWindow?
    private weak var model: AppModel?

    var isVisible: Bool { window?.isVisible ?? false }

    func show(model: AppModel) {
        self.model = model
        let window = self.window ?? makeWindow(model: model)
        self.window = window
        if !window.isVisible { model.windowDidOpen() }
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        // The Dock icon and the menu take a moment after the switch to a
        // regular app; bring the window forward once more after that.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        }
    }

    private func makeWindow(model: AppModel) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Holds"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 760, height: 520)
        let host = NSHostingView(rootView: CalendarWindow(model: model))
        // The window keeps the size the person gives it; SwiftUI only sets the minimum.
        host.sizingOptions = [.minSize]
        window.contentView = host
        window.delegate = self
        window.center()
        // Opens where it was last time.
        window.setFrameAutosaveName("HoldsCalendarWindow")
        return window
    }

    func windowWillClose(_ notification: Notification) {
        model?.windowDidClose()
        NSApp.setActivationPolicy(.accessory)
    }
}
