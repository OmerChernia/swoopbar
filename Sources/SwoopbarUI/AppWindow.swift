import AppKit
import SwiftUI

/// The ordinary windows, Settings and Welcome. They open on the Space in use, also over a full-screen app, and never move the user to another one.
public enum AppWindow {
    public static func make(_ title: String, _ view: some View) -> NSWindow {
        let w = NSWindow(contentViewController: NSHostingController(rootView: view))
        w.title = title
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        w.center()
        return w
    }
    /// The window comes first and the app after it: activating first goes to the Space where the window was left.
    public static func show(_ w: NSWindow) {
        w.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
}
