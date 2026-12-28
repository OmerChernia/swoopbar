import AppKit
import SwoopbarCore
import SwoopbarUI

/// A nearly invisible window on the desktop Space. Activating it is meant to bring that Space back.
final class DesktopAnchor {
    private final class AnchorWindow: NSWindow { override var canBecomeKey: Bool { true } }
    private var windows: [String: NSWindow] = [:]       // by display

    /// Call when a Space changes. The window is only placed while a desktop Space is showing.
    func refresh(onDesktop: Bool, _ screen: NSScreen?, _ display: String) {
        guard onDesktop, let screen else { return }
        let w = windows[display] ?? make()
        if w.isVisible, w.isOnActiveSpace, screen.frame.contains(w.frame.origin) { return }
        windows[display] = w
        w.setFrameOrigin(screen.frame.origin)
        w.orderOut(nil)
        w.orderBack(nil)
    }
    private func make() -> NSWindow {
        let w = AnchorWindow(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.alphaValue = 0.01
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.collectionBehavior = [.managed, .ignoresCycle, .fullScreenNone]
        w.setAccessibilityElement(false)
        return w
    }
    func isReady(_ display: String) -> Bool { windows[display]?.isVisible == true }
    func activate(_ display: String) {
        NSApp.activate()
        windows[display]?.makeKeyAndOrderFront(nil)
    }
}

/// Moves to an app and watches, in short steps, whether both the app and its Space arrived.
final class AppJumper {
    struct Step { let name: String; let run: () -> Bool }       // false = could not even try
    private let spaces: SpaceReader
    private let log: DiagnosticLog
    let anchor = DesktopAnchor()
    private var watcher: Timer?
    private var heading: (id: String, at: TimeInterval)?
    private var display: String?         // of the last jump; it stays the same until the jump is over, wherever the pointer goes
    private var state: SpaceReader.Snapshot { spaces.snapshot(display: display) }
    private static let patience = 1.2
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private var recency = SpaceRecency()
    private var splitFocus = SplitFocus()
    private(set) lazy var instant = InstantSpaces(spaces: spaces, log: log)
    private var generation = 0           // changes with every jump
    private var pressed = false          // a press since the last jump: no fallback may move the screen now
    var wantsInstant: () -> Bool = { true }

    init(spaces: SpaceReader, log: DiagnosticLog) { self.spaces = spaces; self.log = log }

    /// Where a jump that is still sliding will end, so that a quick next press starts from there.
    func headingTo(on display: String?) -> String? { heading.flatMap { display == self.display && now - $0.at < Self.patience ? $0.id : nil } }

    /// Every new press and jump calls this: no old check may act any more.
    func cancelPending() { watcher?.invalidate(); watcher = nil; heading = nil; pressed = true }

    /// Call on every Space change.
    func spaceChanged() {
        let screen = NSScreen.underCursor, s = spaces.snapshot(screen: screen)
        for id in s.shown where id != s.current?.id { recency.note(id) }
        if let current = s.current { recency.note(current.id) }
        noteFocus(s)
        anchor.refresh(onDesktop: s.current?.kind == .desktop, screen, s.display)
    }

    /// Call when another app gets the keyboard.
    func noteFocus(_ s: SpaceReader.Snapshot? = nil) {
        let s = s ?? spaces.snapshot(display: nil)
        splitFocus.note(Self.frontApp, shown: s.shown, all: s.placesAnywhere)
    }
    /// The desktop that the desktop tile leads to.
    func desktop(of s: SpaceReader.Snapshot) -> Int? { recency.latest(of: s.order.filter(s.desktopIDs.contains)) }

    /// `id` is a tile, or an app. `onDesktop` picks the app's regular windows rather than its full-screen one.
    /// `raise` replaces the plain activation, to end on one chosen window.
    /// `landed` is called once: when an instant jump is over, or at once when macOS slides.
    func jump(to id: String, on display: String?, onDesktop: Bool = false, raise: (() -> Void)? = nil, landed: @escaping () -> Void = {}) {
        cancelPending()
        generation += 1
        pressed = false
        heading = (id, now)
        self.display = display
        let s = state
        if wantsInstant(), InstantSpaces.isAllowed, let space = targetSpace(id, onDesktop: onDesktop, s) {
            let g = generation
            let (app, window) = landing(id, in: space, s)
            instant.go(to: space, on: display) { [weak self] arrived, ms in
                defer { landed() }
                guard let self, self.generation == g else { return }
                self.log.write("jump \(id) method=instant arrived=\(arrived) ms=\(ms) front=\(Self.frontApp)")
                if arrived { self.heading = nil; if let raise { raise() } else { self.focus(app, window: window) } }
                else if self.pressed { self.heading = nil; self.log.write("jump \(id): pressed again, no slide") }
                else if let raise { self.heading = nil; raise() }
                else { self.log.write("jump \(id): asking macOS to slide"); self.slide(to: id, onDesktop: onDesktop) }
            }
            return
        }
        if wantsInstant() { log.write("jump \(id): not instant, \(InstantSpaces.isAllowed ? "no Space found, current \(s.current?.id ?? 0), order \(s.order), desktops \(s.desktopIDs.sorted())" : "not allowed")") }
        landed()
        if let raise { heading = nil; raise(); return }
        slide(to: id, onDesktop: onDesktop)
    }

    /// Only moves to a Space, without choosing an app. False at once if instant moves are off.
    func visit(_ space: Int, on display: String?, done: @escaping (Bool) -> Void) {
        cancelPending()
        generation += 1
        pressed = false
        guard wantsInstant(), InstantSpaces.isAllowed else { done(false); return }
        let g = generation
        instant.go(to: space, on: display) { [weak self] arrived, ms in
            guard let self, self.generation == g else { return }
            self.log.write("visit \(space) arrived=\(arrived) ms=\(ms)")
            done(arrived)
        }
    }

    /// Typing must go to the app right after a jump. Looks once more a moment later and asks again if another app has the keyboard.
    private func checkFocus(_ id: String) {
        let g = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, self.generation == g, !self.pressed, Self.frontApp != id else { return }
            self.log.write("focus is on \(Self.frontApp) instead of \(id), asking again")
            NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.activate(options: [])
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                guard let self, self.generation == g, !self.pressed, Self.frontApp != id else { return }
                self.log.write("focus STILL on \(Self.frontApp) instead of \(id)")
            }
        }
    }

    /// The Space of this display to show for an app, or nil if it has none here. Dock swipes move only the display under the pointer.
    private func targetSpace(_ id: String, onDesktop: Bool, _ s: SpaceReader.Snapshot) -> Int? {
        let desktop = desktop(of: s)
        if id == AppID.desktop { return desktop }
        let full = onDesktop ? [] : s.places(ofTile: id).map(\.space)
        if let space = recency.latest(of: full) { return space }
        if let w = spaces.desktopWindows(s).first(where: { $0.bundleID == id && $0.isVisible }) {
            guard let space = spaces.space(ofWindow: w.id) else { return desktop }
            return s.order.contains(space) ? space : nil        // on another display: activating it is enough
        }
        if !onDesktop, let pair = recency.latest(of: s.places.filter { $0.has(id) }.map(\.space)) { return pair }
        return id == AppID.finder && NSRunningApplication.runningApplications(withBundleIdentifier: id).first != nil ? desktop : nil
    }

    /// Who gets the keyboard there. In a pair it is the app that had it last, always by its window: the app may have others elsewhere.
    private func landing(_ id: String, in space: Int, _ s: SpaceReader.Snapshot) -> (app: String, window: (id: Int, pid: pid_t)?) {
        if let p = s.places.first(where: { $0.space == space }), p.apps.count > 1, let a = p.has(id) ? p.apps.first(where: { $0.id == id }) : splitFocus.app(in: p) {
            return (a.id, a.window.map { ($0.id, $0.pid) })
        }
        return (id, chosenWindow(id, in: space, s))
    }

    /// An app that is also on another display could answer with its window there, and move that display.
    /// One that is also in a pair could answer with that window. So this window is named; nil if there is no doubt.
    private func chosenWindow(_ id: String, in space: Int, _ s: SpaceReader.Snapshot) -> (id: Int, pid: pid_t)? {
        let inPair = s.places.contains { $0.apps.count > 1 && $0.has(id) }
        guard id != AppID.desktop, inPair || !s.others.isEmpty else { return nil }
        let full = s.fullScreenWindowsAnywhere(of: id)
        let onDesktops = s.others.flatMap { spaces.desktopWindows(spaces.snapshot(display: $0.display)) }.contains { $0.bundleID == id && $0.isVisible }
        guard inPair || onDesktops || full.contains(where: { !s.order.contains($0.space) }) else { return nil }
        if let w = full.first(where: { $0.space == space }) { return (w.window.id, w.window.pid) }
        return spaces.desktopWindows(s).first { $0.bundleID == id && $0.isVisible }.map { ($0.id, $0.pid) }
    }

    /// The Space is already right, so activating only moves the keyboard and slides nothing.
    private func focus(_ id: String, window: (id: Int, pid: pid_t)?) {
        if let window {
            WindowRaiser.raise(window: window.id, pid: window.pid)
            checkFocus(id)
            return
        }
        if id != AppID.desktop {
            NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.activate(options: [])
            checkFocus(id)
            return
        }
        let g = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self, self.generation == g, !self.pressed else { return }
            let s = self.state
            // macOS usually picks a window by itself. If a full-screen app still has the keyboard, give it to Finder.
            if s.current?.kind == .desktop, !s.fullScreenWindowsAnywhere(of: Self.frontApp).isEmpty, !self.spaces.desktopWindows(s).contains(where: { $0.bundleID == Self.frontApp && $0.isVisible }) {
                NSRunningApplication.runningApplications(withBundleIdentifier: AppID.finder).first?.activate(options: [])
            }
        }
    }

    /// The way that needs no permission: macOS slides to the app.
    private func slide(to id: String, onDesktop: Bool) {
        heading = (id, now)
        let s = state
        if id == AppID.desktop { jumpToDesktop(s); return }
        let pair = TileID.isPair(id) ? s.places(ofTile: id).first : nil
        let appID = pair.flatMap { splitFocus.appToActivate(in: $0, all: s.placesAnywhere) }?.id ?? id
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: appID).first else {
            log.write("jump \(id) method=launch")
            open(id)
            return
        }
        if id == AppID.finder, s.places(ofTile: id).isEmpty { jumpToDesktop(s, then: app); return }
        let front: () -> Bool = { Self.frontApp == appID }
        // Measured on macOS 27.2: activate moved to the right Space every time. The exact-window call of SkyLight
        // never did, and left the app in front on the wrong Space, where activate has nothing left to do.
        let activate = Step(name: "activate") { app.activate(options: []) }
        let again = Step(name: "activate-again") {        // first put another app (ours) in front
            NSApp.activate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { app.activate(options: []) }
            return true
        }
        var full = onDesktop ? [] : s.places(ofTile: id).map(\.space)
        if full.isEmpty, !onDesktop { full = s.fullScreenWindowsAnywhere(of: id).map(\.space) }
        if !full.isEmpty {
            let stuck = front() && s.shown.isDisjoint(with: full)
            run(stuck ? [again] : [activate, again], target: id, from: s) { front() && !$0.shown.isDisjoint(with: full) }
        } else if s.all.isEmpty {
            run([activate], target: id, from: s) { _ in front() }       // Spaces cannot be read
        } else if case let windows = spaces.desktopWindows(s).filter({ $0.bundleID == id && $0.isVisible }), !windows.isEmpty {
            let places = Set(windows.compactMap { spaces.space(ofWindow: $0.id) })
            run([activate, again], target: id, from: s) { front() && (places.isEmpty ? $0.current?.kind == .desktop : !$0.shown.isDisjoint(with: places)) }
        } else {
            // Running, but every window is minimised, hidden or closed: only a reopen brings one back.
            run([Step(name: "reopen") { [weak self] in self?.open(id); return true }], target: id, from: s) { _ in front() }
        }
    }

    /// Finder counts as present on every Space (it owns the desktop picture), so activating it moves nowhere.
    private func jumpToDesktop(_ s: SpaceReader.Snapshot, then finder: NSRunningApplication? = nil) {
        let target = finder == nil ? AppID.desktop : AppID.finder
        if s.current?.kind == .desktop { heading = nil; finder?.activate(options: []); return }
        run(desktopSteps(s), target: target, from: s) { now in
            guard now.current?.kind == .desktop else { return false }
            // Our own invisible window must not keep the keyboard.
            if let f = finder ?? (NSApp.isActive ? NSRunningApplication.runningApplications(withBundleIdentifier: AppID.finder).first : nil) { f.activate(options: []) }
            return true
        }
    }
    func desktopSteps(_ s: SpaceReader.Snapshot) -> [Step] {
        var steps: [Step] = []
        // An app that has windows only on the desktop brings its Space along.
        let full = s.fullScreenApps
        if let w = spaces.desktopWindows(s).first(where: { $0.isVisible && $0.bundleID != AppID.finder && !full.contains($0.bundleID) }),
           let app = NSRunningApplication(processIdentifier: w.pid) {
            steps.append(Step(name: "activate-\(w.bundleID)") { app.activate(options: []) })
        }
        steps.append(Step(name: "anchor") { [weak self] in
            guard let self, self.anchor.isReady(s.display) else { return false }
            self.anchor.activate(s.display)
            return true
        })
        return steps
    }

    private func run(_ steps: [Step], target: String, from start: SpaceReader.Snapshot, arrived: @escaping (SpaceReader.Snapshot) -> Bool) {
        guard let step = steps.first else {
            heading = nil
            log.write("jump \(target) gave up, front=\(Self.frontApp) space=\(state.current?.id ?? 0)")
            return
        }
        let rest = Array(steps.dropFirst()), began = now
        guard step.run() else {
            log.write("jump \(target) method=\(step.name) refused")
            run(rest, target: target, from: start, arrived: arrived)
            return
        }
        let t = Timer(timeInterval: 0.025, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            let snapshot = self.state, current = snapshot.current
            let ok = arrived(snapshot), waited = self.now - began
            guard ok || waited >= Self.patience else { return }
            timer.invalidate()
            self.watcher = nil
            // On another Space by now: either the user moved on or macOS chose another window. Do not fight it.
            let moved = !ok && current?.id != start.current?.id
            self.log.write("jump \(target) method=\(step.name) arrived=\(ok) ms=\(Int(waited * 1000)) front=\(Self.frontApp) space=\(start.current?.id ?? 0)->\(current?.id ?? 0)\(moved ? " stopped: other Space" : "")")
            if ok || moved { self.heading = nil } else { self.run(rest, target: target, from: start, arrived: arrived) }
        }
        RunLoop.main.add(t, forMode: .common)
        watcher = t
    }
    static var frontApp: String { NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "-" }

    private func open(_ id: String) {
        guard let url = AppCatalog.url(for: id) else { return }
        let c = NSWorkspace.OpenConfiguration()
        c.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: c)
    }
}

/// A small local file: ~/Library/Logs/Swoopbar/swoopbar.log.
/// App ids and results only, never window titles.
final class DiagnosticLog {
    private let queue = DispatchQueue(label: "swoopbar.log", qos: .utility)
    private let file: LogFile
    init(name: String = "swoopbar") {
        file = LogFile(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Swoopbar/\(name).log"), limit: 200_000)
    }
    private let format: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"; return f }()

    func write(_ message: String) {
        let date = Date()
        queue.async { [self] in file.append(format.string(from: date) + " " + message) }
    }
}

/// Lists and raises single windows. Needs Accessibility, which is asked for only from a button.
/// Titles go to the screen and nowhere else.
final class WindowRaiser {
    private let queue = DispatchQueue(label: "swoopbar.ax", qos: .userInitiated)
    private var elements: [Int: AXUIElement] = [:]        // main thread only
    private var request = 0

    static var isTrusted: Bool { AXIsProcessTrusted() }
    static func askPermission() {
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    /// `except` are window numbers to leave out: Accessibility also lists what shows on other displays.
    func windows(pid: pid_t, except: Set<Int> = [], completion: @escaping ([WindowItem]) -> Void) {
        request += 1
        let r = request
        queue.async { [weak self] in
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.7)
            var found: [(AXUIElement, WindowItem)] = []
            for (i, w) in (Self.value(app, kAXWindowsAttribute) as? [AXUIElement] ?? []).enumerated() {
                AXUIElementSetMessagingTimeout(w, 0.7)
                guard Self.value(w, "AXFullScreen") as? Bool != true else { continue }
                if !except.isEmpty, let n = FullScreenMaker.number(w), except.contains(n) { continue }
                found.append((w, WindowItem(id: i, title: Self.value(w, kAXTitleAttribute) as? String ?? "",
                                            isMinimized: Self.value(w, kAXMinimizedAttribute) as? Bool ?? false)))
            }
            DispatchQueue.main.async {
                guard let self, self.request == r else { return }
                self.elements = Dictionary(uniqueKeysWithValues: found.map { ($0.1.id, $0.0) })
                completion(found.map(\.1))
            }
        }
    }

    func element(_ id: Int) -> AXUIElement? { elements[id] }

    func raise(_ w: AXUIElement, pid: pid_t) {
        queue.async {
            if Self.value(w, kAXMinimizedAttribute) as? Bool == true {
                AXUIElementSetAttributeValue(w, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            }
            AXUIElementPerformAction(w, kAXRaiseAction as CFString)
            AXUIElementSetAttributeValue(w, kAXMainAttribute as CFString, kCFBooleanTrue)
            DispatchQueue.main.async { NSRunningApplication(processIdentifier: pid)?.activate(options: []) }
        }
    }
    func forget() { elements = [:]; request += 1 }

    /// One window by its number, once its Space shows. The app comes to the front in any case.
    static func raise(window: Int, pid: pid_t) {
        DispatchQueue.global(qos: .userInitiated).async {
            if let w = FullScreenMaker.windows(pid, fullScreen: true).first(where: { FullScreenMaker.number($0) == window }) {
                AXUIElementPerformAction(w, kAXRaiseAction as CFString)
                AXUIElementSetAttributeValue(w, kAXMainAttribute as CFString, kCFBooleanTrue)
            }
            DispatchQueue.main.async { NSRunningApplication(processIdentifier: pid)?.activate(options: []) }
        }
    }

    static func value(_ e: AXUIElement, _ name: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }
}
