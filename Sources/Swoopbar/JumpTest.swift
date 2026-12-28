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
    private var began = ProcessInfo.processInfo.systemUptime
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
                    if CommandLine.arguments.contains("--join-dry") { dryJoin() } else if CommandLine.arguments.contains("--join-test") { try await join() }
                    else if CommandLine.arguments.contains("--move-test") { try await move() }
                    else if CommandLine.arguments.contains("--carry-test") { try await carry() }
                    else if CommandLine.arguments.contains("--panel-test") { try await panel() } else { try await windows() }
                } catch { note("STOPPED: \((error as? Stop)?.why ?? "\(error)")") }
                closeTestWindow()
                for p in pairApps where p.isRunning { p.terminate() }
                if !pairApps.isEmpty { try? await pause(1.5, false) }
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

    // MARK: Joining, with three windows of its own

    /// Everything of the join test that shows and moves nothing.
    @MainActor private func dryJoin() {
        let s = state
        note("dry: offered \(SpacesJoiner.isOffered), Mission Control open \(InstantSpaces.missionControlIsOpen), Spaces \(s.order.count), full screen \(s.places.count)")
        for d in NSScreen.screens {
            let l = spaces.snapshot(display: d.uuid).all.first { $0.display == d.uuid }
            note("dry: display \((d.uuid ?? "-").prefix(4)) \(d.frame) scale \(d.backingScaleFactor), its own Spaces \(l != nil), showing \(l?.current ?? 0)")
        }
        dryCarry()
        for n in Self.names { note("dry: \(n) there \(FileManager.default.isExecutableFile(atPath: Self.program(n).path))") }
    }
    private static let names = ["PairA", "PairB", "PairC"]
    private static func program(_ n: String) -> URL { Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("\(n).app/Contents/MacOS/Swoopbar") }
    /// Neighbours in both directions, then across the third window, always behind a cover like that of the overview. About a minute.
    @MainActor private func join() async throws {
        guard let screen = NSScreen.main else { return }
        try await quiet()
        guard let desktop = state.order.first(where: state.desktopIDs.contains) else { return }
        try await go("desktop", desktop)
        var w: [PairWindow] = []
        for n in Self.names {
            let p = Process()
            p.executableURL = Self.program(n)
            p.arguments = ["--pair-window"]
            try p.run()
            pairApps.append(p)
            try await pause(1.5, true)
            let pid = p.processIdentifier
            guard let id = (CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []).first(where: {
                $0[kCGWindowOwnerPID as String] as? Int32 == pid && Int(($0[kCGWindowBounds as String] as? [String: Double])?["Width"] ?? 0) == 640
            })?[kCGWindowNumber as String] as? Int else { throw Stop(why: "no test window") }
            w.append(PairWindow(id: id, pid: pid))
        }
        let maker = FullScreenMaker(spaces: spaces, instant: instant) { true }, cover = OverviewPanel()
        defer { cover.hide("test over") }
        for (n, x) in zip(Self.names, w) {
            let o = await maker.make(.init(pid: x.pid, window: x.id, element: nil))
            note("\(n) full screen: \(o)")
            guard case .done = o else { return }
            try await pause(0.8, true)
        }
        func at(_ x: PairWindow) -> Int { state.here?.spaces.firstIndex { $0.windows.contains { $0.id == x.id } } ?? -1 }
        func others() -> [Int] { let mine = Set(w.map(\.id)); return state.here?.spaces.filter { s in !s.windows.contains { mine.contains($0.id) } }.map(\.id) ?? [] }
        let before = others()
        func round(_ name: String, _ a: PairWindow, _ b: PairWindow, _ side: PairSide, _ pace: SpacesJoiner.Pace, fromDesktop: Bool = false) async throws {
            if now - began > 62 { note("no time left for \(name)"); return }
            cover.place(screen.frame, reason: "cover", takesKeyboard: false)
            cover.model.startMerging(["test"], "Test: joining two windows of its own")
            cover.letThrough(true)
            try await pause(0.3, true)
            var looks = 0, gaps = 0
            let watch = Task { @MainActor in while !Task.isCancelled { looks += 1; if !Self.isOnTop(cover.window) { gaps += 1 }; try? await Task.sleep(nanoseconds: 30_000_000) } }
            defer { watch.cancel() }
            let t = now
            if fromDesktop {
                // As from the lower row of the overview.
                guard case .done(let own) = await maker.make(.init(pid: a.pid, window: a.id, element: nil)) else { note("\(name): no full screen"); return }
                _ = await maker.wait(1.5) { self.state.current?.id == own }
                await maker.pause(0.6)
                note("\(name): full screen after \(Int((now - t) * 1000))")
            }
            guard let j = SpacesJoiner(spaces: spaces, display: state.display) else { return }
            j.pace = pace
            let i = at(a), k = at(b), o = await j.join(a, to: b, side: side)
            inputFrom = now
            note("\(name) \(i)->\(k), usual side \(SpacesBar.side(from: i, to: k)): \(o) ms=\(Int((now - t) * 1000))\(j.stages) | cover: \(looks) looks, \(gaps) not on top | others kept \(others() == before)")
            if case .joined(let shared) = o {
                var seen: [Int] = []
                for _ in 0..<25 { let c = state.current?.id ?? 0; if seen.last != c { seen.append(c) }; try? await Task.sleep(nanoseconds: 40_000_000) }
                note("after it: on \(seen), shared \(shared)")
                let world = PairSplitter(maker: maker, spaces: spaces, display: state.display, pair: [a, b]), t = now
                let r = await PairMaker.split(a, b, in: world)
                note("split: \(r) ms=\(Int((now - t) * 1000))\(world.stages) | others kept \(others() == before), places \(w.map(at))")
            }
            cover.letThrough(false); cover.hide("next")
            if o == .cancelled { throw Stop(why: "a click stopped it") }
            try await pause(0.8, false)
        }
        note("places \(w.map(at))")
        func row() -> [PairWindow] { w.sorted { at($0) < at($1) } }
        var r = row()
        try await round("neighbours, usual side", r[1], r[0], .right, .quick)
        r = row()
        try await round("neighbours, other side", r[1], r[0], .left, .quick)
        r = row()
        try await round("across one, other side", r[0], r[2], .right, .quick)
        r = row()
        let down = await maker.perform(.leaveFullScreen, .init(pid: r[2].pid, window: r[2].id, element: nil, fullScreenSpace: state.here?.spaces.first { $0.windows.contains { $0.id == r[2].id } }?.id))
        note("one back to the desktop: \(down)")
        try await pause(0.6, false)
        try await round("from the desktop, left", r[2], r[0], .left, .quick, fromDesktop: true)
    }
    // MARK: From one display to another, with one window of its own

    /// Needs two displays with their own Spaces. Both are covered like by the overview. About half a minute.
    @MainActor private func move() async throws {
        let start = state, other = NSScreen.screens.compactMap(\.uuid).first { d in d != start.display && start.all.contains { $0.display == d } }
        guard let other, let a = NSScreen.with(uuid: start.display), let b = NSScreen.with(uuid: other) else { note("needs two displays, each with its own Spaces"); return }
        try await quiet()
        let maker = FullScreenMaker(spaces: spaces, instant: instant) { true }, homes = start.all.map { ($0.display, $0.current) }
        note("displays \(a.frame) scale \(a.backingScaleFactor), \(b.frame) scale \(b.backingScaleFactor), showing \(homes.map { $0.1 ?? 0 })")
        let p = Process()
        p.executableURL = Self.program("PairA"); p.arguments = ["--pair-window"]
        try p.run()
        pairApps.append(p)
        try await pause(2, true)
        let pid = p.processIdentifier
        guard let w = (CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []).first(where: {
            $0[kCGWindowOwnerPID as String] as? Int32 == pid && Int(($0[kCGWindowBounds as String] as? [String: Double])?["Width"] ?? 0) == 640
        })?[kCGWindowNumber as String] as? Int else { throw Stop(why: "no test window") }
        func at() -> (display: String, full: Int?)? {
            let all = spaces.snapshot(display: start.display).all
            if let d = all.first(where: { $0.spaces.contains { $0.windows.contains { $0.id == w } } }) { return (d.display, d.spaces.first { $0.windows.contains { $0.id == w } }?.id) }
            let s = spaces.space(ofWindow: w)
            return all.first { $0.spaces.contains { $0.id == s } }.map { ($0.display, nil) }
        }
        let covers = [OverviewPanel(), OverviewPanel()]
        for (c, s) in zip(covers, [a, b]) { c.place(s.frame, reason: "cover", takesKeyboard: false); c.model.startMerging(["test"], "Test: moving one window of its own between the displays"); c.letThrough(true) }
        defer { covers.forEach { $0.hide("test over") } }
        try await pause(0.4, true)
        note("both covers on the screen: \(covers.map { Self.isOnTop($0.window) })")
        let small = "minimised, as a window"
        for (name, full) in [("window, as a window", false), ("window, to full screen", true), ("full screen, to full screen", true), ("full screen, as a window", false), (small, false)] {
            guard let from = at() else { throw Stop(why: "the window is on no display") }
            let to = from.display == start.display ? other : start.display, t = now
            if name == small { note("minimise: \(await maker.perform(.minimize, .init(pid: pid, window: w, element: nil), on: from.display))") }
            let m = WindowMover(maker: maker, spaces: spaces, window: .init(pid: pid, window: w, element: nil, fullScreenSpace: from.full), id: w, from: from.display, to: to) { $0.order.first(where: $0.desktopIDs.contains) }
            var looks = 0, gaps = 0
            let watch = Task { @MainActor in while !Task.isCancelled { looks += 1; if !covers.allSatisfy({ Self.isOnTop($0.window) }) { gaps += 1 }; try? await Task.sleep(nanoseconds: 30_000_000) } }
            let o = await WindowMove.run(fullScreen: full, in: m)
            watch.cancel()
            let end = at()
            note("\(name): \(o) ms=\(Int((now - t) * 1000))\(m.stages) | on the other display \(end?.display == to), full screen \(end?.full != nil), frame \(WindowMover.bounds(w) ?? .zero) | covers: \(looks) looks, \(gaps) not on top")
            if o == .stuck { throw Stop(why: "stuck") }
            try await pause(0.5, true)
        }
        p.terminate(); try? await pause(1, false)
        for (d, home) in homes { if let home, spaces.snapshot(display: d).all.first(where: { $0.display == d })?.current != home { note("home on \(d.prefix(4)): \(await maker.go(home, on: d))") } }
    }
    // MARK: A full-screen Space from one display to another, without leaving full screen

    private static func box(_ s: NSScreen) -> SpacesBar.Box? {
        (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID).map(CGDisplayBounds).map { .init(x: $0.minX, y: $0.minY, width: $0.width, height: $0.height) }
    }
    /// The ways of the pointer between all displays, all their points checked to be on a display. Moves nothing.
    @MainActor private func dryCarry() {
        note("dry: direct call there \(SpaceCarrier.isThere), reads back \(SpaceCarrier.isReadBack), carry test \(NSScreen.screens.count > 1 ? "possible" : "needs two displays")")
        let all = NSScreen.screens.compactMap(Self.box)
        for (i, a) in all.enumerated() { for (j, b) in all.enumerated() where i != j {
            for share in [0.2, 0.5, 0.8] {
                let way = SpacesBar.way(from: .init(x: a.x + a.width * share, y: a.y + 77), on: a, to: .init(x: b.x + b.width - 150, y: b.y + 60), on: b)
                let off = way?.filter { p in !all.contains { p.x >= $0.x && p.x < $0.x + $0.width && p.y >= $0.y && p.y < $0.y + $0.height } }.count
                let longest = way.map { w in zip(w, w.dropFirst()).map { hypot($0.x - $1.x, $0.y - $1.y) }.max() ?? 0 }
                note("dry: way \(i)->\(j) from \(share): \(way?.count ?? 0) steps, \(off ?? -1) off the displays, longest \(Int(longest ?? 0))")
            }
        } }
    }
    /// One window of its own: moved by a direct call, by its thumbnail, and in the present way, there and back each. Both displays covered.
    @MainActor private func carry() async throws {
        let start = state, homes = start.all.map { ($0.display, $0.current) }
        guard let other = NSScreen.screens.compactMap(\.uuid).first(where: { d in d != start.display && start.all.contains { $0.display == d } }) else { note("needs two displays, each with its own Spaces"); return }
        let maker = FullScreenMaker(spaces: spaces, instant: instant) { true }
        var failure: Error?
        do { try await carryRounds(maker, start, other) } catch { failure = error }
        // In every case: the window and its Space go, and both displays show what they showed.
        for p in pairApps where p.isRunning { p.terminate() }
        try? await pause(1.2, false)
        for (d, home) in homes { if let home, spaces.snapshot(display: d).all.first(where: { $0.display == d })?.current != home { note("home on \(d.prefix(4)): \(await maker.go(home, on: d))") } }
        let end = spaces.snapshot(display: start.display).all
        note("RESTORED: Spaces as before \(end.map { $0.spaces.map(\.id) } == start.all.map { $0.spaces.map(\.id) }), showing as before \(end.map(\.current) == start.all.map(\.current)), Mission Control open \(InstantSpaces.missionControlIsOpen)")
        if let failure { throw failure }
    }
    @MainActor private func carryRounds(_ maker: FullScreenMaker, _ start: SpaceReader.Snapshot, _ other: String) async throws {
        guard let a = NSScreen.with(uuid: start.display), let b = NSScreen.with(uuid: other) else { return }
        try await quiet()
        note("displays \(a.frame), \(b.frame), Spaces \(start.all.map(\.spaces.count))")
        let p = Process()
        p.executableURL = Self.program("PairA"); p.arguments = ["--pair-window"]
        try p.run()
        pairApps.append(p)
        try await pause(1.5, true)
        let pid = p.processIdentifier
        guard let w = (CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []).first(where: {
            $0[kCGWindowOwnerPID as String] as? Int32 == pid && Int(($0[kCGWindowBounds as String] as? [String: Double])?["Width"] ?? 0) == 640
        })?[kCGWindowNumber as String] as? Int else { throw Stop(why: "no test window") }
        let covers = [OverviewPanel(), OverviewPanel()]
        for (c, s) in zip(covers, [a, b]) { c.place(s.frame, reason: "cover", takesKeyboard: false); c.model.startMerging(["test"], "Test: moving one window of its own between the displays"); c.letThrough(true) }
        defer { covers.forEach { $0.hide("test over") } }
        try await pause(0.3, true)
        guard case .done = await maker.make(.init(pid: pid, window: w, element: nil)) else { throw Stop(why: "the test window did not get full screen") }
        try await pause(0.8, true)

        func all() -> [DisplaySpaces] { spaces.snapshot(display: start.display).all }
        func at() -> (display: String, space: Int)? { for d in all() { if let s = d.spaces.first(where: { $0.windows.contains { $0.id == w } }) { return (d.display, s.id) } }; return nil }
        func shown(_ d: String) -> Int? { all().first { $0.display == d }?.current }
        func rest() -> [[Int]] { all().map { $0.spaces.filter { !$0.windows.contains { $0.id == w } }.map(\.id) } }
        let before = rest()
        /// Puts a desktop on the display that has the window, so that its Space is not the one that shows.
        func aside() async throws {
            guard let p = at(), shown(p.display) == p.space, let d = all().first(where: { $0.display == p.display })?.spaces.first(where: { $0.kind == .desktop })?.id else { return }
            guard await maker.go(d, on: p.display) else { throw Stop(why: "no way to the desktop") }
            try await pause(0.6, true)
        }
        /// True if it arrived on the other display, still full screen.
        func round(_ name: String, _ work: (_ from: (display: String, space: Int), _ to: String) async -> String) async throws -> Bool {
            if now - began > 48 { note("no time left for \(name)"); return false }
            guard let from = at() else { throw Stop(why: "the window is on no display") }
            let to = from.display == start.display ? other : start.display, wasShown = shown(from.display) == from.space, t = now
            var looks = 0, gaps = 0
            let watch = Task { @MainActor in while !Task.isCancelled { looks += 1; if !covers.allSatisfy({ Self.isOnTop($0.window) }) { gaps += 1 }; try? await Task.sleep(nanoseconds: 30_000_000) } }
            let said = await work(from, to), ms = Int((now - t) * 1000)
            watch.cancel()
            inputFrom = now
            for _ in 0..<10 where at() == nil { try? await pause(0.05, false) }
            let end = at(), moved = end?.display == to, kept = rest() == before, sane = all().allSatisfy { d in d.spaces.contains { $0.id == d.current } }
            note("\(name) (\(from.display == start.display ? "main to other" : "other to main"), \(wasShown ? "shown" : "not shown")): \(said) ms=\(ms) | moved \(moved), full screen \(end != nil), same Space \(end?.space == from.space), shows there \(end.map { shown($0.display) == $0.space } ?? false) | other Spaces kept \(kept), lists sane \(sane) | covers: \(looks) looks, \(gaps) not on top")
            if !kept || !sane { throw Stop(why: "the other Spaces are not as before") }
            if InstantSpaces.missionControlIsOpen { throw Stop(why: "Mission Control stayed open") }
            if said.hasPrefix("cancelled") { throw Stop(why: "a click stopped it") }
            try await pause(0.7, true)
            return moved
        }
        func direct(_ from: (display: String, space: Int), _ to: String) async -> String {
            let t = now, count = all().first { $0.display == to }?.spaces.count ?? 0
            guard SpaceCarrier.move(from.space, to: to, at: count) else { return "not there" }
            guard await maker.wait(1.5, { at()?.display == to }) else { return "refused" }
            let there = Int((now - t) * 1000)
            guard let p = at() else { return "lost" }
            if shown(to) != p.space { _ = await maker.go(p.space, on: to) }
            return "moved=\(there) shown=\(Int((now - t) * 1000))"
        }
        func thumbnail(_ from: (display: String, space: Int), _ to: String) async -> String {
            guard let j = SpacesJoiner(spaces: spaces, display: from.display) else { return "no display" }
            let o = await j.carry(window: w, named: "PairA", to: to)
            return "\(o)\(j.stages)"
        }
        func present(_ from: (display: String, space: Int), _ to: String) async -> String {
            let m = WindowMover(maker: maker, spaces: spaces, window: .init(pid: pid, window: w, element: nil, fullScreenSpace: from.space), id: w, from: from.display, to: to) { $0.order.first(where: $0.desktopIDs.contains) }
            return "\(await WindowMove.run(fullScreen: true, in: m))\(m.stages)"
        }
        for (name, work) in [("direct call", direct), ("thumbnail", thumbnail)] as [(String, ((display: String, space: Int), String) async -> String)] {
            try await aside()
            guard try await round(name, work) else { continue }
            // Back again, now from the Space that shows. If macOS does not allow that, once more from the desktop.
            if try await !round("\(name), back", work) { try await aside(); _ = try await round("\(name), back again", work) }
        }
        _ = try await round("present way", present)
        _ = try await round("present way, back", present)
    }
    /// Above every window of the Dock and the window manager, and really on the screen.
    private static func isOnTop(_ w: NSWindow) -> Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        for x in list {
            if x[kCGWindowNumber as String] as? Int == w.windowNumber { return true }
            let b = x[kCGWindowBounds as String] as? [String: Double] ?? [:]
            if ["Dock", "WindowManager", "Window Manager"].contains(x[kCGWindowOwnerName as String] as? String), (b["Height"] ?? 0) > 60, x[kCGWindowAlpha as String] as? Double ?? 0 > 0 { return false }
        }
        return false
    }
    private var inputFrom: TimeInterval = 0
    private var hadInput: Bool {
        inputKind != nil
    }
    /// The join test does nothing with the pointer between its drags, so a mouse that moves a little doesn't matter there.
    private var allowsMoves = false
    /// Only which kind it was, for the notes.
    private var inputKind: String? {
        var kinds: [(CGEventType, String)] = [(.rightMouseDown, "right button"), (.otherMouseDown, "other button"), (.scrollWheel, "wheel"), (.keyDown, "key"), (.flagsChanged, "modifier key")]
        kinds.append((.leftMouseDown, "left button")); if !allowsMoves { kinds.append((.mouseMoved, "pointer moved")) }
        let since = now - max(began + 0.2, inputFrom)
        return kinds.first { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0.0) < since }?.1
    }
    /// Waits for hands off, at most 25 s, before anything moves.
    @MainActor private func quiet() async throws {
        let from = now, all: [CGEventType] = [.mouseMoved, .leftMouseDown, .leftMouseDragged, .rightMouseDown, .otherMouseDown, .scrollWheel, .keyDown, .flagsChanged]
        while (all.map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min() ?? 99) < 3 {
            guard now - from < 25 else { throw Stop(why: "the mouse or the keyboard was in use for 25 s, nothing was moved") }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        let waited = Int(now - from)
        began = now; allowsMoves = true
        note("quiet after \(waited) s")
    }
    private var pairApps: [Process] = []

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
        if check, let kind = inputKind { throw Stop(why: "input from the user: \(kind)") }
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

/// One window of a test app that can share the screen. Ends by itself.
final class PairWindowApp: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    func applicationWillFinishLaunching(_ n: Notification) {
        let main = NSMenu(), first = NSMenuItem(), second = NSMenuItem(), menu = NSMenu(title: "Window")
        menu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        first.submenu = NSMenu(); second.submenu = menu
        main.addItem(first); main.addItem(second)
        menu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        NSApp.mainMenu = main; NSApp.windowsMenu = menu
    }
    func applicationDidFinishLaunching(_ n: Notification) {
        let name = Bundle.main.bundleURL.deletingPathExtension().lastPathComponent, n = ["PairA", "PairB"].firstIndex(of: name) ?? 2
        let w = NSWindow(contentRect: NSRect(x: 200 + n * 350, y: 300, width: 640, height: 400), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.title = "Swoopbar test \(name)"
        w.isReleasedWhenClosed = false
        w.collectionBehavior = .fullScreenPrimary
        w.backgroundColor = [NSColor.systemTeal, .systemOrange, .systemPurple][n]
        w.makeKeyAndOrderFront(nil)
        window = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 150) { NSApp.terminate(nil) }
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
