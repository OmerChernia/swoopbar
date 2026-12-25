#if DEBUG       // not in the app that build-app.sh makes: another program could start these with the app's permissions
import AppKit
import SwoopbarCore
import SwoopbarUI

/// `Swoopbar --jump-test <result file>`: times instant moves between Spaces and watches the order, then returns.
/// Then full screen on and off, minimise and close, on windows of its own. `--window-test` does only that part, `--panel-test` only watches the overview during jumps. Stops at the first mouse or keyboard input from the user.
final class JumpTest: NSObject, NSApplicationDelegate {
    private let spaces = SpaceReader()
    private lazy var instant = InstantSpaces(spaces: spaces, log: DiagnosticLog(name: "jump-test"))
    private var lines: [String] = []
    private let began = ProcessInfo.processInfo.systemUptime
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private struct Stop: Error { let why: String }
    private var state: SpaceReader.Snapshot { spaces.snapshot(screen: .underCursor) }

    func applicationDidFinishLaunching(_ n: Notification) {
        Task { @MainActor in
            let home = state.current?.id ?? 0
            note("start \(home) order \(state.order) allowed \(InstantSpaces.isAllowed)")
            if InstantSpaces.isAllowed {
                do {
                    if CommandLine.arguments.contains("--jump-test") { try await all() }
                    if CommandLine.arguments.contains("--panel-test") { try await panel() } else { try await windows() }
                } catch { note("STOPPED: \((error as? Stop)?.why ?? "\(error)")") }
                closeTestWindow()
                if state.current?.id != home { _ = try? await go("home", home, check: false) }
                if state.current?.id != home, let app = app(on: home) { app.activate(options: []); try? await pause(1.2, false) }
            }
            note("end \(state.current?.id ?? 0), back home: \(state.current?.id == home), order \(state.order)")
            NSApp.terminate(nil)
        }
    }

    @MainActor private func all() async throws {
        for (name, step) in [("right 1", 1), ("left 1", -1), ("right 3", 3), ("left 3", -3), ("right 2", 2), ("left 2", -2)] {
            // From a Space with room on that side.
            let s = state, i = s.order.firstIndex(of: s.current?.id ?? 0) ?? 0
            if !s.order.indices.contains(i + step) { try await go("make room", s.order[step > 0 ? 0 : s.order.count - 1]) }
            let t = state, j = t.order.firstIndex(of: t.current?.id ?? 0) ?? 0
            guard t.order.indices.contains(j + step) else { note("\(name) skipped"); continue }
            try await go(name, t.order[j + step])
        }
        for _ in 0..<2 {
            try await go("last", state.order.last!)
            try await go("first", state.order.first!)
            try await go("last", state.order.last!)
            if let d = state.desktopIDs.first { try await go("desktop", d) }
            for space in state.order.filter({ !state.desktopIDs.contains($0) }).prefix(3) {
                try await go("full screen", space)
            }
            if let d = state.desktopIDs.first { try await go("desktop", d) }
        }
    }

    /// Does the overview stay on the screen while the Spaces change underneath? First the ordinary way, to see that the
    /// measuring notices the gap at all, then in our own Space.
    @MainActor private func panel() async throws {
        let overview = OverviewPanel(), icon = NSWorkspace.shared.icon(for: .applicationBundle)
        overview.model.tiles = ["a", "b", "c"].map { TileModel(id: $0, name: "test", icon: icon, tint: RGB(0.5, 0.5, 0.5)) }
        overview.host.log = { [weak self] in self?.note($0) }
        guard let screen = NSScreen.underCursor, let home = state.current?.id else { return }
        defer { overview.hide("test over") }
        let full = state.order.filter { !state.desktopIDs.contains($0) }, desktop = state.order.first(where: state.desktopIDs.contains)
        for own in [false, true] {
            overview.host.usesOwnSpace = own
            for target in [full.first, full.last, desktop, full.first].compactMap({ $0 }) {
                overview.place(screen.frame, reason: own ? "own Space" : "ordinary", takesKeyboard: own)
                try await pause(0.4, true)
                overview.host.isCovering = true
                overview.host.watch("move to \(target), keyboard \(overview.window.isKeyWindow)", limit: 0.6)
                try await go("under the panel", target)
                overview.hide("next")
                try await pause(0.3, true)
            }
        }
        try await go("home", home)
    }

    private var child: Process?
    private func closeTestWindow() {
        guard let child else { return }
        child.terminate(); child.waitUntilExit()
        self.child = nil
        Thread.sleep(forTimeInterval: 1)        // its Space goes away
    }
    /// A second process of this app with three empty windows; no window of the user is touched.
    @MainActor private func windows() async throws {
        guard let desktop = state.order.first(where: state.desktopIDs.contains) else { return }
        try await go("desktop", desktop)
        let p = Process()
        p.executableURL = Bundle.main.executableURL
        p.arguments = ["--test-window"]
        try p.run()
        child = p
        try await pause(1.5, true)
        let pid = p.processIdentifier
        func window(_ width: Int) -> Int? {
            (CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []).first {
                $0[kCGWindowOwnerPID as String] as? Int32 == pid && Int(($0[kCGWindowBounds as String] as? [String: Double])?["Width"] ?? 0) == width
            }?[kCGWindowNumber as String] as? Int
        }
        guard let normal = window(400), let fixed = window(401), let asking = window(402) else { note("test windows not found"); return }
        let maker = FullScreenMaker(spaces: spaces, instant: instant) { true }
        func space(_ w: Int) -> Int? { state.all.flatMap(\.spaces).first { $0.windows.contains { $0.id == w } }?.id }
        func look(_ w: Int) -> String {
            space(w).map { "full screen \($0)" } ?? spaces.desktopWindows(state).first { $0.id == w }.map { $0.isVisible ? "on the desktop" : "minimised" } ?? "closed"
        }
        func away() async throws {
            if let other = state.order.first(where: { !state.desktopIDs.contains($0) && $0 != space(normal) }) { try await go("away", other) }
        }
        func step(_ name: String, _ w: Int, _ work: (FullScreenMaker.Target) async -> FullScreenMaker.Outcome) async throws {
            try await away()
            let t = now, before = look(w), from = state.current?.id ?? 0
            let outcome = await work(.init(pid: pid, window: w, element: nil, fullScreenSpace: space(w)))
            note("\(name): \(outcome) ms=\(Int((now - t) * 1000)) window \(before) -> \(look(w)), Space \(from) -> \(state.current?.id ?? 0)")
            try await pause(0.8, true)
        }
        try await step("fixed window to full screen", fixed) { await maker.make($0) }
        try await step("to full screen", normal) { await maker.make($0) }
        try await step("down from full screen", normal) { await maker.perform(.leaveFullScreen, $0) }
        try await step("to full screen again", normal) { await maker.make($0) }
        try await step("minimise from full screen", normal) { await maker.perform(.minimize, $0) }
        try await step("minimised to full screen", normal) { await maker.make($0) }
        try await step("close in full screen", normal) { await maker.perform(.close, $0) }
        try await step("minimise", fixed) { await maker.perform(.minimize, $0) }
        try await step("close minimised", fixed) { await maker.perform(.close, $0) }
        try await step("close a window that refuses", asking) { await maker.perform(.close, $0) }
    }

    private func app(on space: Int) -> NSRunningApplication? {
        state.all.flatMap(\.spaces).first { $0.id == space }?.windows.first.flatMap { NSRunningApplication(processIdentifier: $0.pid) }
    }

    @MainActor private func go(_ name: String, _ target: Int, check: Bool = true) async throws {
        let before = state
        let steps = SpaceSteps.between(before.current?.id ?? 0, target, in: before.order) ?? 0
        let t = now
        var result: (Bool, Int)?
        instant.go(to: target, on: before.display) { result = ($0, $1) }
        while result == nil, now - t < 2.5 { try await pause(0.01, check) }
        let arrived = result?.0 ?? false
        if arrived { app(on: target)?.activate(options: []) }
        // Watch for a second: does the Space stay, and when does macOS rearrange?
        var order = before.order, changes: [String] = [], left = false
        let after = now
        while now - after < 0.9 {
            try await pause(0.02, check)
            let s = state
            if s.order != order { order = s.order; changes.append("\(Int((now - after) * 1000))ms \(order)") }
            if arrived, s.current?.id != target { left = true }
        }
        note("\(name) steps=\(steps) arrived=\(arrived) ms=\(result?.1 ?? -1) stayed=\(!left) front=\(AppJumper.frontApp) reordered=\(changes.isEmpty ? "no" : changes.joined(separator: "; "))")
        if !arrived { throw Stop(why: "a move did not arrive") }        // do not pile more swipes on a confused Dock
    }

    @MainActor private func pause(_ seconds: Double, _ check: Bool) async throws {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
        guard check else { return }
        let kinds: [CGEventType] = [.mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .keyDown, .flagsChanged]
        let idle = kinds.map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min() ?? .infinity
        if idle < now - began - 0.2 { throw Stop(why: "input from the user") }
    }
    private func note(_ s: String) {
        lines.append(String(format: "%6.2f ", now - began) + s)
        try? (lines.joined(separator: "\n") + "\n").write(toFile: CommandLine.arguments.last!, atomically: true, encoding: .utf8)
    }
}

/// `Swoopbar --record-touches <file>`: 75 seconds of finger positions, sizes and times, to tune the gesture. Only when the user agreed.
final class TouchRecording: NSObject, NSApplicationDelegate {
    private let source = TrackpadSource()
    private var lines: [String] = []
    private var began: TimeInterval?
    func applicationDidFinishLaunching(_ n: Notification) {
        source.onFrame = { [weak self] _, touches, time in
            guard let self else { return }
            if self.began == nil { self.began = time }
            self.lines.append(String(format: "%.3f", time - self.began!) + touches.map { String(format: " %d,%.1f,%.1f,%.1f", $0.id, $0.x, $0.y, $0.size) }.joined())
        }
        source.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + 75) { [self] in
            source.stop()
            try? (lines.joined(separator: "\n") + "\n").write(toFile: CommandLine.arguments.last!, atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
        }
    }
}

/// Harmless windows for the test above: one that can be full screen, one that cannot, one that refuses to close. Ends by itself.
final class TestWindow: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var windows: [NSWindow] = []
    func applicationDidFinishLaunching(_ n: Notification) {
        for i in 0..<3 {
            let w = NSWindow(contentRect: NSRect(x: 300 + i * 420, y: 400, width: 400 + i, height: 250),
                             styleMask: i == 0 ? [.titled, .closable, .miniaturizable, .resizable] : [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "Swoopbar test"
            w.isReleasedWhenClosed = false
            w.collectionBehavior = i == 0 ? .fullScreenPrimary : .fullScreenNone
            if i == 2 { w.delegate = self }
            w.orderFrontRegardless()
            windows.append(w)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { NSApp.terminate(nil) }
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { false }
}
#endif
