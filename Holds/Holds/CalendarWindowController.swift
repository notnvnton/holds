import AppKit
import SwiftUI

/// Owns the big window. While it is open Holds is a regular app, with a Dock
/// icon, Cmd+Tab and its menu at the top of the screen. When it closes, Holds
/// goes back to living in the menu bar only.
///
/// Why the Dock icon: a menu-bar-only app is not reliably brought to the
/// front, so its window can open behind other apps (checked on Fable,
/// 2026-11-18, Apple forum thread 836619).
///
/// Build Zh (2026-11-26): a closed window is let go, with its SwiftUI views,
/// and the next Open builds a fresh one. Before, the hidden window stayed in
/// memory until Holds quit (measured: about 146 to 160 MB in the menu bar,
/// IOSurface 45 to 59 MB, 477 AppKit views alive with the window closed).
/// The window still opens where it was: its frame is saved by name.
@MainActor
final class CalendarWindowController: NSObject, NSWindowDelegate {
    static let shared = CalendarWindowController()

    private var window: NSWindow?
    private weak var model: AppModel?

    private static let frameName = "HoldsCalendarWindow"
    /// The window is on screen at its size. Before that, and while it is
    /// taken apart, AppKit and SwiftUI resize it themselves, and those sizes
    /// must not replace the one the person chose.
    private var keepsFrame = false

    override init() {
        super.init()
        // Quitting does not close the window first.
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveFrame() }
        }
    }

    var isVisible: Bool { window?.isVisible ?? false }

    func show(model: AppModel) {
        self.model = model
        let isNew = self.window == nil
        let window = self.window ?? makeWindow(model: model)
        self.window = window
        if !window.isVisible { model.windowDidOpen() }
        model.applyDockPolicy()
        window.makeKeyAndOrderFront(nil)
        if isNew {
            // The toolbar and the side panel join the window as it appears
            // and can change its size once more.
            window.setFrameUsingName(Self.frameName)
            keepsFrame = true
        }
        NSApp.activate()
        // The Dock icon and the menu take a moment after the switch to a
        // regular app; bring the window forward once more after that.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        }
    }

    private func makeWindow(model: AppModel) -> NSWindow {
        // A hosting controller, not a bare hosting view: only then does the
        // window take the SwiftUI title, toolbar and side panel and draw them
        // as system parts, with their material (sceneBridgingOptions, macOS 14+).
        let controller = NSHostingController(rootView: CalendarWindow(model: model))
        // The window keeps the size the person gives it; SwiftUI only sets the minimum.
        controller.sizingOptions = [.minSize]
        controller.sceneBridgingOptions = .all
        let window = NSWindow(contentViewController: controller)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.title = "Holds"
        // Holds lets go of the window itself, below, once it has closed.
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 760, height: 520)
        window.setContentSize(NSSize(width: 1180, height: 760))
        window.center()
        // Opens where it was last time, also after the window was let go.
        // Saved by hand and not by autosave, which also keeps the sizes the
        // window passes through while it is built and taken apart.
        window.setFrameUsingName(Self.frameName)
        window.delegate = self
        return window
    }

    private func saveFrame() {
        guard keepsFrame, let window, !window.styleMask.contains(.fullScreen) else { return }
        window.saveFrame(usingName: Self.frameName)
    }

    func windowDidEndLiveResize(_ notification: Notification) { saveFrame() }

    func windowDidMove(_ notification: Notification) { saveFrame() }

    func windowWillClose(_ notification: Notification) {
        saveFrame()
        keepsFrame = false
        // Leaves the Dock unless the person keeps Holds there.
        model?.windowDidClose()
        model?.applyDockPolicy()

        // Build Zh: let the closed window go. Not inside this callback, where
        // AppKit is still closing it, but right after. If it was opened
        // again in between, it stays.
        guard let closing = notification.object as? NSWindow, closing === window else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window === closing else { return }
            // Opened again in between: its size counts again.
            guard !closing.isVisible else {
                self.keepsFrame = true
                return
            }
            closing.delegate = nil
            closing.contentViewController = nil
            self.window = nil
        }
    }
}
