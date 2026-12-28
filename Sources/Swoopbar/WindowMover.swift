import AppKit
import SwoopbarCore

/// The steps of `WindowMove` on a real window, through Accessibility.
@MainActor final class WindowMover: MoveWorld {
    private let maker: FullScreenMaker, spaces: SpaceReader
    private let pid: pid_t, window: Int, source: String, target: String
    private let desktops: [String: Int?]             // where to put it on each display
    private let homes: [String: Int?]                // what each display showed at the start
    private let back: Int?                           // what the first display shows instead, if the window's own Space showed there
    private let startCancels: Int
    private var element: AXUIElement?
    private var home: CGRect?                        // its first place, as Accessibility counts
    /// Milliseconds to each stage, for the log.
    private(set) var stages = ""
    private let began = ProcessInfo.processInfo.systemUptime
    /// The full-screen Space on the other display, at the end.
    private(set) var space: Int?

    /// `desktop` tells which desktop of a display to use while it shows none.
    init(maker: FullScreenMaker, spaces: SpaceReader, window t: FullScreenMaker.Target, id: Int, from source: String, to target: String, back: Int? = nil, desktop: (SpaceReader.Snapshot) -> Int?) {
        self.maker = maker; self.spaces = spaces; self.source = source; self.target = target; self.back = back
        pid = t.pid; window = id; element = t.element
        let a = spaces.snapshot(display: source), b = spaces.snapshot(display: target)
        homes = [source: a.current?.id, target: b.current?.id]
        desktops = [source: spaces.space(ofWindow: id).flatMap { a.desktopIDs.contains($0) ? $0 : nil } ?? desktop(a), target: b.current?.kind == .desktop ? b.current?.id : desktop(b)]
        startCancels = maker.cancels
    }
    private func stage(_ s: String) { stages += " \(s)=\(Int((ProcessInfo.processInfo.systemUptime - began) * 1000))" }
    private func display(_ s: MoveSide) -> String { s == .source ? source : target }
    /// nil if that display is gone.
    private func list(_ display: String) -> DisplaySpaces? { spaces.snapshot(display: display).all.first { $0.display == display } }
    private var place: (display: String, space: Space)? {
        for d in spaces.snapshot(display: source).all { if let s = d.spaces.first(where: { $0.kind == .fullScreen && $0.windows.contains { $0.id == window } }) { return (d.display, s) } }
        return nil
    }

    var isStopped: Bool { maker.cancels != startCancels }
    var isFullScreen: Bool { place != nil }
    /// Accessibility lists only windows of the Spaces that show.
    private func found() async -> AXUIElement? {
        if let element { return element }
        guard let app = NSRunningApplication(processIdentifier: pid) else { return nil }
        if !isFullScreen, let d = desktops[source] ?? nil { _ = await maker.reach(d, app, on: source) }
        if app.isHidden { app.unhide() }
        let pid = pid, window = window
        for _ in 0..<16 where element == nil {
            element = await maker.ax { FullScreenMaker.windows(pid, fullScreen: true).first { FullScreenMaker.number($0) == window } }
            if element == nil { await maker.pause(0.05) }
        }
        return element
    }
    func canBeFullScreen() async -> Bool {
        // Not found from here is no answer yet; the full screen itself will show it.
        guard let e = await found() else { return true }
        return await maker.canSet(e, "AXFullScreen")
    }
    func isMinimized() async -> Bool {
        guard let e = await found() else { return false }
        return await maker.ax { WindowRaiser.value(e, kAXMinimizedAttribute) as? Bool ?? false }
    }
    func setMinimized(_ on: Bool) async -> Bool {
        guard let e = await found() else { return false }
        await maker.ax { _ = AXUIElementSetAttributeValue(e, kAXMinimizedAttribute as CFString, on ? kCFBooleanTrue : kCFBooleanFalse) }
        for _ in 0..<30 { await maker.pause(0.05); if await isMinimized() == on { await maker.pause(0.3); stage(on ? "down" : "up"); return true } }
        return false
    }
    func leave() async -> Bool {
        let p = place
        let o = await maker.perform(.leaveFullScreen, .init(pid: pid, window: window, element: nil, fullScreenSpace: p?.space.id), on: p?.display)
        stage("left")
        guard case .done = o else { return false }
        await still()
        stage("still")
        return true
    }
    /// macOS still moves the window after its Space has changed. Goes on once it rests, at the latest after 0.4 s.
    private func still() async {
        var last = Self.bounds(window), same = 0
        for _ in 0..<13 {
            await maker.pause(0.03)
            let now = Self.bounds(window)
            same = now != nil && now == last ? same + 1 : 0
            last = now
            if same >= 3 { return }
        }
    }
    func enter(on side: MoveSide) async -> Bool {
        guard let e = await found() else { return false }
        let d = display(side)
        if place == nil { _ = await maker.ax { AXUIElementSetAttributeValue(e, "AXFullScreen" as CFString, kCFBooleanTrue) } }
        // Some apps answer late although they obey, so only the new Space counts.
        _ = await maker.wait(4) { self.place != nil }
        guard let p = place else { stage("notFull"); return false }
        guard p.display == d else { stage("fullElsewhere"); _ = await leave(); return false }
        _ = await maker.wait(1.5) { self.list(d)?.current == p.space.id }
        await still()
        if side == .target { space = p.space.id }
        stage("full")
        return true
    }

    func put(on side: MoveSide) async -> Bool {
        let d = display(side)
        guard let e = await found(), let app = NSRunningApplication(processIdentifier: pid), let screen = NSScreen.with(uuid: d) else { return false }
        if home == nil { home = await frame(e) }
        guard let home else { return false }
        // Onto a full-screen Space of another app no window can go, so the desktop has to show there.
        if list(d)?.currentSpace?.kind != .desktop {
            guard let desktop = desktops[d] ?? nil, await maker.reach(desktop, app, on: d) else { stage("noDesktop"); return false }
            await maker.pause(0.15)
        }
        guard await maker.canSet(e, kAXPositionAttribute) else { stage("fixed"); return false }
        let height = NSScreen.screens.first?.frame.height ?? 0
        let room = DisplayMap.flipped(screen.visibleFrame, height: height), whole = DisplayMap.flipped(screen.frame, height: height)
        var goal = home
        if side == .target {
            let from = NSScreen.with(uuid: source).map { DisplayMap.flipped($0.visibleFrame, height: height) } ?? home
            goal = DisplayMap.fit(home, from: from, to: room)
        }
        await set(e, goal.origin)
        if let now = await frame(e), now.size != goal.size {
            await maker.ax { var s = goal.size; if let v = AXValueCreate(.cgSize, &s) { AXUIElementSetAttributeValue(e, kAXSizeAttribute as CFString, v) } }
            // One that cannot be so small keeps its title bar where it can be reached.
            if let now = await frame(e), now.width > room.width || now.height > room.height { goal.origin = room.origin }
            await set(e, goal.origin)
        }
        let isThere = await maker.wait(1.5) {
            guard let b = Self.bounds(self.window), whole.contains(CGPoint(x: b.midX, y: b.minY + 10)), let s = self.spaces.space(ofWindow: self.window) else { return false }
            return self.list(d)?.spaces.contains { $0.id == s && $0.kind == .desktop } == true
        }
        stage(isThere ? "put" : "notPut")
        return isThere
    }
    private func set(_ e: AXUIElement, _ p: CGPoint) async {
        await maker.ax { var p = p; if let v = AXValueCreate(.cgPoint, &p) { AXUIElementSetAttributeValue(e, kAXPositionAttribute as CFString, v) } }
        await maker.pause(0.06)
    }
    private func frame(_ e: AXUIElement) async -> CGRect? {
        await maker.ax {
            guard let p = WindowRaiser.value(e, kAXPositionAttribute), CFGetTypeID(p) == AXValueGetTypeID(), let s = WindowRaiser.value(e, kAXSizeAttribute), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
            var r = CGRect.zero
            return AXValueGetValue(p as! AXValue, .cgPoint, &r.origin) && AXValueGetValue(s as! AXValue, .cgSize, &r.size) ? r : nil
        }
    }
    static func bounds(_ window: Int) -> CGRect? {
        guard let b = (CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(window)) as? [[String: Any]])?.first?[kCGWindowBounds as String] as? [String: Double] else { return nil }
        return CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
    }

    /// Shows again what a display showed at the start. If that was the Space of the window, and the window is gone from there: what showed before it.
    func goHome(_ side: MoveSide) async {
        let d = display(side)
        guard let first = homes[d] ?? nil, let now = list(d) else { return }
        let isThere = now.spaces.contains { $0.id == first }
        if !isThere, place?.display == d { return }          // full screen again after a move that failed
        guard let goal = isThere ? first : side == .source ? back : nil, now.current != goal, now.spaces.contains(where: { $0.id == goal }) else { return }
        _ = await maker.go(goal, on: d)
        stage(isThere ? "home" : "back")
    }
}
