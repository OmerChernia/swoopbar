import AppKit
import SwiftUI
import SwoopbarCore

private func configure(_ p: NSPanel) {
    p.isOpaque = false
    p.backgroundColor = .clear
    p.hasShadow = false
    p.level = .popUpMenu
    p.hidesOnDeactivate = false
    p.isReleasedWhenClosed = false
    p.animationBehavior = .none
    p.appearance = NSAppearance(named: .darkAqua)
    p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
}

/// Shows a panel, checks a few frames later that it really is on the screen, and makes a new one if it is not.
/// On macOS 27.2 a panel once stayed invisible on one full-screen Space for minutes while macOS took it as open.
public final class PanelHost {
    /// What is wrong with a panel that should be at `frame`, or nil.
    public var problem: (NSWindow, NSRect) -> String? = PanelHost.missing
    /// Whether the window server knows it. It learns of a new or reopened panel some 40 ms after the main thread has time again,
    /// so soon after a show an unknown panel is only late. Making another one then only cost time.
    public var isKnown: (NSWindow) -> Bool = PanelHost.isListed
    private static let late: TimeInterval = 0.15
    private var free: TimeInterval?              // when the main thread had time after the last show
    public var log: (String) -> Void = { _ in }
    public private(set) var window: NSPanel
    public var isOpen: Bool { life.isOpen }
    /// Changes with every show and hide.
    public var turn: Int { life.turn }
    /// While the panel covers a jump nothing may touch it but its own fade.
    public var isCovering = false
    /// Off only to compare in a test, or after the panel did not show up in our own Space.
    public var usesOwnSpace = true
    private let name: String
    private let make: () -> NSPanel
    private let front: (NSPanel) -> Void
    private var life = PanelLife()
    private var frame = NSRect.zero
    /// While a panel replaces another, losing the keyboard means nothing.
    public private(set) var isRebuilding = false

    init(name: String, make: @escaping () -> NSPanel, front: @escaping (NSPanel) -> Void) {
        self.name = name; self.make = make; self.front = front
        window = make()
    }
    func show(at frame: NSRect, reason: String) {
        let turn = life.show()
        self.frame = frame
        isCovering = false
        log("\(name) show (\(reason))")
        window.setFrame(frame, display: true)
        bringUp()
        free = nil
        // Counted from when the main thread has time: the overviews of other displays are made in the same go.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.life.turn == turn else { return }
            self.free = ProcessInfo.processInfo.systemUptime
            for delay in PanelLife.checks {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.check(turn, "after \(Int(delay * 1000)) ms") }
            }
        }
    }
    private func bringUp() {
        front(window)
        if usesOwnSpace { PanelSpace.shared?.hold(window) }
    }
    /// Looks at the panel about every 8 ms until it is hidden, or for `limit` seconds, and logs how long it was not there.
    public func watch(_ what: String, limit: TimeInterval, done: @escaping (_ looks: Int, _ missing: Int) -> Void = { _, _ in }) {
        let turn = life.turn, end = ProcessInfo.processInfo.systemUptime + limit
        var looks = 0, gone = 0
        let t = Timer(timeInterval: 0.008, repeats: true) { [weak self] t in
            guard let self, self.life.mayCheck(turn), ProcessInfo.processInfo.systemUptime < end else {
                t.invalidate()
                self?.log("\(self?.name ?? "") during \(what): \(looks) looks, \(gone) without the panel")
                done(looks, gone)
                return
            }
            looks += 1
            if self.problem(self.window, self.frame) != nil { gone += 1 }
        }
        RunLoop.main.add(t, forMode: .common)
    }
    /// Also worth a call when the Space has changed under an open panel.
    public func check(_ when: String) { check(life.turn, when) }
    private func check(_ turn: Int, _ when: String) {
        guard life.mayCheck(turn), !isCovering, let wrong = problem(window, frame) else { return }
        if !isKnown(window), free.map({ ProcessInfo.processInfo.systemUptime - $0 < Self.late }) ?? true { return }
        guard life.mayRebuild(turn) else { log("\(name) NOT VISIBLE \(when): \(wrong)"); return }
        log("\(name) NOT VISIBLE \(when): \(wrong), making a new panel")
        isRebuilding = true
        if !life.mayRebuildAgain { usesOwnSpace = false }        // last try: the ordinary way
        let old = window
        window = make()
        window.ignoresMouseEvents = old.ignoresMouseEvents
        window.setFrame(frame, display: true)
        bringUp()
        old.orderOut(nil)
        old.contentView = nil
        isRebuilding = false
    }
    /// `done` runs after the fade, unless the panel was shown again.
    func hide(reason: String, done: @escaping () -> Void = {}) -> Bool {
        guard let turn = life.hide() else { return false }
        isCovering = false
        log("\(name) hide (\(reason))")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in
            guard let self, self.life.mayFinishHiding(turn) else { return }
            self.window.orderOut(nil)
            done()
        }
        return true
    }

    private static func info(_ w: NSWindow) -> [String: Any]? {
        guard w.windowNumber > 0 else { return nil }
        return (CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(w.windowNumber)) as? [[String: Any]])?.first
    }
    public static func isListed(_ w: NSWindow) -> Bool { info(w) != nil }
    /// Asks the window server, not AppKit: AppKit may believe that a window is visible when it is on another Space.
    public static func missing(_ w: NSWindow, _ frame: NSRect) -> String? {
        let info = info(w)
        let onScreen = info?[kCGWindowIsOnscreen as String] as? Bool ?? false
        let alpha = info?[kCGWindowAlpha as String] as? Double ?? 0
        guard !onScreen || alpha < 0.99 || w.frame != frame else { return nil }
        return "listed=\(info != nil) onScreen=\(onScreen) alpha=\(alpha) frame=\(w.frame) wanted=\(frame) appkit visible=\(w.isVisible) activeSpace=\(w.isOnActiveSpace)"
    }
}

/// The strip: never takes focus and lets clicks through.
public final class StripPanel {
    public let model = StripModel()
    public let host: PanelHost

    public init() {
        let model = model
        host = PanelHost(name: "strip", make: {
            let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
            configure(panel)
            panel.ignoresMouseEvents = true
            let view = NSHostingView(rootView: StripView(model: model))
            view.sizingOptions = []       // the panel decides its size, not the content
            panel.contentView = view
            return panel
        }, front: { $0.orderFrontRegardless() })
    }

    public func show(on screen: NSScreen, reason: String) {
        model.tileWidth = StripLayout.tileWidth(count: model.tiles.count, screenWidth: screen.frame.width)
        let height = model.tileWidth * 1.1 + 100
        let top = min(screen.visibleFrame.maxY, screen.frame.maxY - max(screen.safeAreaInsets.top, 24))
        // Whole points, or the frame that comes back is not the one asked for.
        place(NSRect(x: screen.frame.minX, y: (top - height).rounded(), width: screen.frame.width, height: height.rounded()), reason: reason)
    }
    public func place(_ frame: NSRect, reason: String) {
        model.visible = true
        host.show(at: frame, reason: reason)
    }
    public func hide(_ reason: String) { if host.hide(reason: reason) { model.visible = false } }
}

/// Accepts the very first click even if the panel is not key.
private final class FirstClickHost<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The overview: takes the keyboard while open (for Escape) without activating the app.
public final class OverviewPanel {
    private final class Panel: NSPanel {
        var onEscape: () -> Void = {}
        var onLostKeyboard: () -> Void = {}
        var takesKeyboard = true
        override var canBecomeKey: Bool { takesKeyboard }
        override func keyDown(with event: NSEvent) { if event.keyCode == 53 { onEscape() } else { super.keyDown(with: event) } }
        override func cancelOperation(_ sender: Any?) { onEscape() }
        override func resignKey() { super.resignKey(); onLostKeyboard() }
    }
    public let model = OverviewModel()
    public private(set) var host: PanelHost!
    public var window: NSWindow { host.window }
    public var isOpen: Bool { host.isOpen }
    private var takesKeyboard = true

    public init() {
        host = PanelHost(name: "overview", make: { [weak self, model] in
            let panel = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
            configure(panel)
            panel.takesKeyboard = self?.takesKeyboard ?? true
            let view = FirstClickHost(rootView: OverviewView(model: model))
            view.sizingOptions = []
            panel.contentView = view
            panel.onEscape = { if model.paletteTile != nil { model.paletteTile = nil } else { model.onClose("escape") } }
            panel.onLostKeyboard = { [weak self, weak panel] in
                guard let self, let panel, panel === self.host.window, self.isOpen, self.takesKeyboard, !self.host.isRebuilding, !model.isBusy else { return }
                model.onClose("lost keyboard")
            }
            return panel
        }, front: { [weak self] in if self?.takesKeyboard ?? true { $0.makeKeyAndOrderFront(nil) } else { $0.orderFrontRegardless() } })
    }
    /// With several displays only one overview has the keyboard.
    public func show(on screen: NSScreen, reason: String, takesKeyboard: Bool = true) { place(screen.frame, reason: reason, takesKeyboard: takesKeyboard) }
    /// Escape works again after another app was in front, or after the overview of another display had the keyboard.
    public func takeKeyboard() {
        takesKeyboard = true
        (host.window as? Panel)?.takesKeyboard = true
        if isOpen { host.window.makeKey() }
    }
    /// Another overview takes it next; losing it means nothing then.
    public func giveUpKeyboard() { takesKeyboard = false; (host.window as? Panel)?.takesKeyboard = false }
    /// Clicks go through while Mission Control works behind it, and nothing makes a new panel meanwhile.
    public func letThrough(_ on: Bool) { host.isCovering = on; host.window.ignoresMouseEvents = on }
    public func place(_ frame: NSRect, reason: String, takesKeyboard: Bool = true) {
        self.takesKeyboard = takesKeyboard
        (host.window as? Panel)?.takesKeyboard = takesKeyboard
        model.screenWidth = frame.width
        host.window.ignoresMouseEvents = false
        model.visible = true
        host.show(at: frame, reason: reason)
    }
    public func hide(_ reason: String) {
        let closed = host.hide(reason: reason) { [model] in
            model.expandedGroup = nil
            model.windowList = .loading       // drops the titles
        }
        guard closed else { return }
        host.window.ignoresMouseEvents = true
        model.visible = false
        model.paletteTile = nil
        model.hovered = nil; model.pressed = nil
        model.carry = nil; model.notice = nil; model.guest = nil
        model.isReordering = false
        model.isTravelling = false
        model.finishWorking()
        model.uncover()
    }
}
