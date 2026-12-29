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
                    else if let r = ["--direct-test", "--overview-test", "--ways-test"].firstIndex(where: CommandLine.arguments.contains) { try await direct([directRounds, overviewRounds, waysRounds][r]) }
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
        note("dry: Space operations: move \(SpaceOperations.canMove), join \(SpaceOperations.canJoin), read back \(SpaceOperations.isReadBack), tiles \(spaces.tiles().count)")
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
    // MARK: Whole Spaces, moved and joined by a request, with two windows of its own

    /// Both displays covered, about 40 seconds. Mission Control is looked at before the first request and after the last one.
    @MainActor private func direct(_ rounds: @MainActor (FullScreenMaker, SpaceReader.Snapshot) async throws -> Void) async throws {
        guard NSScreen.screens.count > 1, spaces.snapshot(display: nil).all.count > 1 else { note("needs two displays, each with its own Spaces"); return }
        try await quiet()
        guard !InstantSpaces.missionControlIsOpen else { note("Mission Control is open"); return }
        let start = spaces.snapshot(display: nil), homes = start.all.map { ($0.display, $0.current) }
        let maker = FullScreenMaker(spaces: spaces, instant: instant) { true }
        let pointer = CGEvent(source: nil)?.location
        defer { if let pointer { CGWarpMouseCursorPosition(pointer); CGAssociateMouseAndMouseCursorPosition(1) } }
        var failure: Error?
        do { try await rounds(maker, start) } catch { failure = error }
        // In every case: the windows and their Spaces go, and both displays show what they showed.
        for p in pairApps where p.isRunning { p.terminate() }
        try? await pause(1.5, false)
        for (d, home) in homes { if let home, spaces.snapshot(display: d).all.first(where: { $0.display == d })?.current != home { note("home on \(d.prefix(4)): \(await maker.go(home, on: d))") } }
        let end = spaces.snapshot(display: start.display).all
        note("RESTORED: the same Spaces \(end.map { Set($0.spaces.map(\.id)) } == start.all.map { Set($0.spaces.map(\.id)) }), in the same order \(end.map { $0.spaces.map(\.id) } == start.all.map { $0.spaces.map(\.id) }), showing as before \(end.map(\.current) == start.all.map(\.current)), Mission Control open \(InstantSpaces.missionControlIsOpen), leftovers \(end.flatMap(\.spaces).filter { s in !start.all.flatMap(\.spaces).contains { $0.id == s.id } }.count)")
        if let failure { throw failure }
    }
    @MainActor private func directRounds(_ maker: FullScreenMaker, _ start: SpaceReader.Snapshot) async throws {
        var w: [PairWindow] = []
        for n in Self.names.prefix(2) {
            let p = Process()
            p.executableURL = Self.program(n); p.arguments = ["--pair-window"] + (n == Self.names[1] ? ["--wide"] : [])
            try p.run()
            pairApps.append(p)
            let pid = p.processIdentifier
            func window() -> Int? {
                (CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []).first(where: {
                    $0[kCGWindowOwnerPID as String] as? Int32 == pid && [640, 1400].contains(Int(($0[kCGWindowBounds as String] as? [String: Double])?["Width"] ?? 0))
                })?[kCGWindowNumber as String] as? Int
            }
            // An app may start slowly; it counts once its window is on a desktop.
            for _ in 0..<60 where window().flatMap(spaces.space(ofWindow:)).map(start.desktopsAnywhere.contains) != true { try await pause(0.1, true) }
            try await pause(0.6, true)
            guard let id = window() else { throw Stop(why: "no test window") }
            w.append(PairWindow(id: id, pid: pid))
        }
        // Where the windows really are decides, not the pointer and not which display is the first.
        let places = w.map { SpaceMove.displays(of: spaces.space(ofWindow: $0.id), in: start.all) }
        guard let (home, other) = places[0], places[1]?.home == home, let a = NSScreen.with(uuid: home), let b = NSScreen.with(uuid: other) else { throw Stop(why: "the test windows are not on one display") }
        let giveBack = NSScreen.lendPointer(to: home)
        note("windows on \(a.frame), other display \(b.frame), pointer lent \(giveBack != nil), Spaces \(start.all.map(\.spaces.count)), showing desktops \(start.all.map { $0.currentSpace?.kind == .desktop })")
        let covers = [OverviewPanel(), OverviewPanel()]
        for (c, s) in zip(covers, [a, b]) { c.place(s.frame, reason: "cover", takesKeyboard: false); c.model.startMerging(["test"], "Test: moving and joining two windows of its own"); c.letThrough(true) }
        defer { covers.forEach { $0.hide("test over") } }
        try await pause(0.3, true)

        let mine = Set(w.map(\.id))
        func all() -> [DisplaySpaces] { spaces.snapshot(display: home).all }
        func at(_ x: PairWindow) -> (display: String, space: Space, index: Int)? {
            for d in all() { if let i = d.spaces.firstIndex(where: { $0.windows.contains { $0.id == x.id } }) { return (d.display, d.spaces[i], i) } }
            return nil
        }
        func ours(_ all: [DisplaySpaces]) -> Set<Int> { Set(all.flatMap(\.spaces).filter { $0.windows.contains { mine.contains($0.id) } }.map(\.id)) }
        func order(_ all: [DisplaySpaces]) -> [[Int]] { let o = ours(all); return all.map { $0.spaces.map(\.id).filter { !o.contains($0) } } }
        var last = order(all())
        /// After each step: nothing else has changed, or the test ends.
        func check(_ name: String, _ t: TimeInterval, _ said: String) async throws {
            let ms = Int((now - t) * 1000), state = all(), kept = SpaceMove.othersKept(start.all, state, except: ours(state)), sorted = order(state)
            let changed = sorted == last ? "" : " in a new order"          // macOS does that by itself after use
            last = sorted
            let where_ = w.map { x in at(x).map { "\($0.display == home ? "main" : "other")[\($0.index)] \(WindowMover.bounds(x.id).map { "\(Int($0.minX)) \(Int($0.width))x\(Int($0.height))" } ?? "-")" } ?? "no full screen" }
            note("\(name): \(said) ms=\(ms) | \(where_.joined(separator: ", ")) | other Spaces kept \(kept)\(changed), on top \(covers.allSatisfy { Self.isOnTop($0.window) })")
            inputFrom = now
            if !kept { throw Stop(why: "the other Spaces are not as before") }
            if InstantSpaces.missionControlIsOpen { throw Stop(why: "Mission Control stayed open") }
            if now - began > 60 { throw Stop(why: "time") }
            try await pause(0.6, true)
        }
        func look(_ name: String) async throws {
            for (d, n) in [(home, "main"), (other, "other")] {
                let t = now
                guard let j = SpacesJoiner(spaces: spaces, display: d) else { continue }
                try await check("Mission Control \(name), \(n)", t, await j.inspect())
            }
        }
        func carry(_ name: String, _ x: PairWindow, after left: Int? = nil) async throws {
            guard let p = at(x) else { throw Stop(why: "the window is on no display") }
            let c = SpaceCarrier(maker: maker, spaces: spaces), t = now, o = await c.carry(p.space.id, from: p.display, to: p.display == home ? other : home, after: left)
            try await check(name, t, "\(o)\(c.stages), same Space \(at(x)?.space.id == p.space.id)")
            if o != .done { throw Stop(why: "the whole Space did not move") }
        }
        func join(_ name: String, _ side: PairSide) async throws {
            guard let y = at(w[1]) else { throw Stop(why: "the window is on no display") }
            let f = SpaceFuser(maker: maker, spaces: spaces), t = now, o = await f.join(w[0], to: w[1], side: side, on: y.display)
            let p = SpaceJoin.pair(w[0].id, w[1].id, in: y.space.id, spaces.tiles())
            try await check(name, t, "\(o)\(f.stages), wanted \(side), got \(p.flatMap { SpaceJoin.side(of: w[0].id, $0) }.map { "\($0)" } ?? "-"), halves \(p.map { "\(SpaceJoin.halves($0))" } ?? "-")")
            if o != .joined(space: y.space.id) { throw Stop(why: "not joined") }
        }
        func split() async throws {
            let world = PairSplitter(maker: maker, spaces: spaces, display: home, pair: w), t = now
            let o = await PairMaker.split(w[0], w[1], in: world)
            try await check("split, present way", t, "\(o)")
            if o != .done { throw Stop(why: "not split") }
        }

        for x in w {
            let o = await maker.make(.init(pid: x.pid, window: x.id, element: nil), on: home)
            // The Space is there before its window is listed and before macOS has finished showing it.
            let isFull = await maker.wait(3) { at(x).map { p in p.display == home && all().contains { $0.current == p.space.id } } == true && (WindowMover.bounds(x.id)?.width ?? 0) >= a.frame.width * 0.95 }
            guard case .done = o, isFull else { throw Stop(why: "a test window did not get full screen: \(o)") }
            try await pause(0.6, true)
        }
        try await join("join by request, right", .right)
        try await carry("pair", w[0])
        try await carry("pair, back", w[0])
        try await split()
        try await carry("one app to the other display", w[0])
        // As when it is dropped on an app of another display: first over, then together.
        try await carry("and back to join", w[0])
        try await join("join by request, left", .left)
        try await split()
        try await look("after")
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
    /// Starts one of the test apps and waits for its window on a desktop.
    @MainActor private func window(_ name: String, width: Int, _ start: SpaceReader.Snapshot, _ more: [String] = []) async throws -> PairWindow {
        let p = Process()
        p.executableURL = Self.program(name); p.arguments = ["--pair-window", "--width=\(width)"] + more
        try p.run()
        pairApps.append(p)
        let pid = p.processIdentifier
        func find() -> Int? {
            (CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []).first(where: {
                $0[kCGWindowOwnerPID as String] as? Int32 == pid && Int(($0[kCGWindowBounds as String] as? [String: Double])?["Width"] ?? 0) == width
            })?[kCGWindowNumber as String] as? Int
        }
        for _ in 0..<60 where find().flatMap(spaces.space(ofWindow:)).map(start.desktopsAnywhere.contains) != true { try await pause(0.1, true) }
        try await pause(0.6, true)
        guard let id = find() else { throw Stop(why: "no test window") }
        opened.insert(id)
        return PairWindow(id: id, pid: pid)
    }
    /// What our windows look like now, and whether everything else is as before.
    @MainActor private func look(_ name: String, _ t: TimeInterval, _ said: String, _ w: [PairWindow], _ start: SpaceReader.Snapshot, _ home: String) throws {
        let all = spaces.snapshot(display: home).all, mine = opened, tiles = spaces.tiles()
        let ours = Set(all.flatMap(\.spaces).filter { $0.windows.contains { mine.contains($0.id) } }.map(\.id))
        let places = w.map { x -> String in
            let d = all.first { $0.spaces.contains { $0.windows.contains { $0.id == x.id } } }, s = d?.spaces.first { $0.windows.contains { $0.id == x.id } }
            let f = WindowMover.bounds(x.id), tile = tiles.first { $0.window == x.id }
            return "\(d.map { $0.display == home ? "main" : "other" } ?? "-")\(s.map { "/\($0.id)" } ?? "") \(f.map { "\(Int($0.minX)):\(Int($0.width))" } ?? "gone")\(tile.map { SpaceJoin.follow([$0], [f ?? .zero]) ? "" : " NOT ITS TILE \(Int($0.x)):\(Int($0.width))" } ?? "")"
        }
        let kept = SpaceMove.othersKept(start.all, all, except: ours)
        note("\(name): \(said) ms=\(Int((now - t) * 1000)) | \(places.joined(separator: ", ")) | showing \(all.map { $0.current ?? 0 }), other Spaces kept \(kept)")
        inputFrom = now
        if !kept { throw Stop(why: "the other Spaces are not as before") }
        if now - began > 105 { throw Stop(why: "time") }
    }
    @MainActor private func full(_ x: PairWindow, _ maker: FullScreenMaker, _ home: String) async throws {
        let o = await maker.make(.init(pid: x.pid, window: x.id, element: nil), on: home)
        let isFull = await maker.wait(3) { self.spaces.snapshot(display: home).here.map { d in d.spaces.contains { $0.id == d.current && $0.windows.map(\.id) == [x.id] } } == true }
        guard case .done = o, isFull else { throw Stop(why: "a test window did not get full screen: \(o)") }
        try await pause(0.7, true)
    }

    /// The real overview, with settings of its own that are kept nowhere. Only the pointer is missing: what a drop calls is called here.
    @MainActor private func overviewRounds(_ system: FullScreenMaker, _ start: SpaceReader.Snapshot) async throws {
        final class Store: KeyValueStore { var all: [String: Any] = [:]; func object(forKey key: String) -> Any? { all[key] }; func set(_ value: Any?, forKey key: String) { all[key] = value } }
        let a = try await window("PairA", width: 640, start), b = try await window("PairB", width: 1400, start), w = [a, b]
        guard let (home, other) = SpaceMove.displays(of: spaces.space(ofWindow: a.id), in: start.all) else { throw Stop(why: "no two displays") }
        let giveBack = NSScreen.lendPointer(to: home)
        defer { giveBack?() }
        let services = Services(store: Store(), log: DiagnosticLog(name: "overview-test")), overview = OverviewController(services)
        let idA = "io.github.omerchernia.swoopbar.test.a", idB = "io.github.omerchernia.swoopbar.test.b"
        guard let pair = TileID.of([idA, idB]) else { return }
        let center = NSWorkspace.shared.notificationCenter
        nonisolated(unsafe) let it = (services, overview)        // the main queue calls
        let watch = center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                let (services, overview) = it
                services.jumper.spaceChanged(); services.jumper.instant.note()
                if !overview.overview.isOpen, !services.maker.isRunning { services.noteSpaces() }
                overview.spaceChanged()
            }
        }
        defer { center.removeObserver(watch); SpaceFuser.forget() }
        func isOpen() -> Bool { overview.overview.isOpen }
        func shows(_ x: PairWindow) -> Bool { spaces.snapshot(display: home).here?.currentSpace?.windows.contains { $0.id == x.id } == true }
        func fullSpace(_ x: PairWindow) -> Int? { spaces.snapshot(display: home).all.flatMap(\.spaces).first { $0.windows.contains { $0.id == x.id } }?.id }
        /// Opens the overview, does something, and waits until it is over, whether the overview closes or stays.
        func step(_ name: String, watchesInput: Bool = true, _ act: (OverviewModel) -> Bool) async throws {
            overview.open("test")
            try await pause(0.7, true)
            guard isOpen(), let m = overview.model(home) else { throw Stop(why: "\(name): the overview is not open") }
            let t = now
            guard act(m) else { overview.close("escape"); throw Stop(why: "\(name) did not start") }
            try await pause(0.1, false)
            func isBusy() -> Bool { isOpen() && (overview.isMerging || services.maker.isRunning || [home, other].contains { overview.model($0).map { $0.working != nil || $0.isBusy } ?? false }) }
            while isBusy(), now - t < 16 { try await pause(0.05, watchesInput) }
            let notices = [home, other].compactMap { overview.model($0)?.notice?.text }
            let stayed = isOpen()
            if stayed { inputFrom = now; overview.close("escape"); try await pause(0.6, false) } else { try await pause(0.4, false) }
            try look(name, t, "overview \(stayed ? "stayed" : "closed")\(isBusy() ? " STILL BUSY" : ""), says \(notices)", w, start, home)
            try await pause(0.5, true)
        }
        do {
            services.noteSpaces()
            try await full(b, system, home)
            services.noteSpaces()
            try await step("from the lower row onto an app") { m in
                m.groups.contains { $0.id == idA } && m.joinable(idA).contains(idB) && { m.onJoin(idA, nil, idB, .right); return true }()
            }
            try await step("pair to the other display") { _ in overview.drop(.init(id: pair, window: nil, isTile: true), from: home, to: other, .row(0)) }
            try await step("pair back") { _ in overview.drop(.init(id: pair, window: nil, isTile: true), from: other, to: home, .row(1)) }
            try await step("split") { m in m.tiles.contains { $0.id == pair } && { m.onSplit(pair); return true }() }
            try await step("one app to the other display") { _ in overview.drop(.init(id: idA, window: nil, isTile: true), from: home, to: other, .row(0)) }
            try await step("onto an app of the other display") { _ in
                let item = DragItem(id: idA, window: nil, isTile: true)
                return overview.joinable(item, from: other, to: home).contains(idB) && overview.drop(item, from: other, to: home, .join(idB, .left))
            }
            try await step("split again") { m in m.onSplit(pair); return true }
            // Afterwards the display has to go back to the other one of ours.
            func visit(_ x: PairWindow) async throws { if let s = fullSpace(x), !shows(x) { _ = await services.maker.go(s, on: home); try await pause(0.6, true) }; services.noteSpaces() }
            try await visit(b); try await visit(a)
            try await step("minimise") { m in m.onAction(.minimize, .tile(idA)); return true }
            note("after minimising it shows the app before: \(shows(b))")
            try await full(a, system, home)
            try await visit(b); try await visit(a)
            SpaceFuser.refuses = true
            try await step("refused, so by the drag", watchesInput: false) { m in m.onJoin(idA, nil, idB, .right); return true }
            SpaceFuser.forget()
            if fullSpace(a) == fullSpace(b) { try await step("split a third time") { m in m.onSplit(pair); return true } }
            try await visit(b); try await visit(a)
            try await step("close") { m in m.onAction(.close, .tile(idA)); return true }
            note("after closing it shows the app before: \(shows(b))")
        } catch {
            overview.close("stopped")
            for _ in 0..<60 where overview.isMerging || services.maker.isRunning { try? await pause(0.1, false) }
            if isOpen() { overview.close("test over") }
            throw error
        }
    }

    /// Each way to equal halves alone, an app that needs more than half, and one that is slow.
    @MainActor private func waysRounds(_ maker: FullScreenMaker, _ start: SpaceReader.Snapshot) async throws {
        let a = try await window("PairA", width: 640, start)
        guard let (home, _) = SpaceMove.displays(of: spaces.space(ofWindow: a.id), in: start.all), let screen = NSScreen.with(uuid: home) else { throw Stop(why: "no two displays") }
        let giveBack = NSScreen.lendPointer(to: home)
        let cover = OverviewPanel()
        cover.place(screen.frame, reason: "cover", takesKeyboard: false); cover.model.startMerging(["test"], "Test: joining two windows of its own"); cover.letThrough(true)
        defer { cover.hide("test over"); giveBack?(); SpaceFuser.forget() }
        func round(_ name: String, _ b: PairWindow, way: Int = 0, _ side: PairSide = .right, splits: Bool = true) async throws {
            SpaceFuser.forget(); SpaceFuser.onlyWay = way
            let f = SpaceFuser(maker: maker, spaces: spaces), t = now, o = await f.join(a, to: b, side: side, on: home)
            try look(name, t, "\(o)\(f.stages)", [a, b], start, home)
            guard case .joined = o else { throw Stop(why: "not joined") }
            try await pause(0.4, true)
            guard splits else { return }
            let world = PairSplitter(maker: maker, spaces: spaces, display: home, pair: [a, b]), r = await PairMaker.split(a, b, in: world)
            inputFrom = now
            guard r == .done else { throw Stop(why: "not split: \(r)") }
            try await pause(0.6, true)
        }
        try await full(a, maker, home)
        let b = try await window("PairB", width: 1400, start)
        try await full(b, maker, home)
        try await round("way 3, set the window", b, way: 3)
        try await round("way 3, left", b, way: 3, .left)
        try await round("way 4, the line back", b, way: 4)
        let slow = try await window("PairC", width: 1500, start, ["--slow=1.4"])
        try await full(slow, maker, home)
        try await round("an app that takes 1.4 s", slow, splits: false)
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
    private var pairApps: [Process] = [], opened: Set<Int> = []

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

/// Takes its time for a new size on a full screen, as some apps do.
private final class SlowWindow: NSWindow {
    var slowness = 0.0
    override func setFrame(_ r: NSRect, display: Bool) {
        if slowness > 0, r.size != frame.size, styleMask.contains(.fullScreen) { Thread.sleep(forTimeInterval: slowness) }
        super.setFrame(r, display: display)
    }
}

/// One window of a test app that can share the screen. Ends by itself.
final class PairWindowApp: NSObject, NSApplicationDelegate {
    private static func argument(_ name: String) -> Double? { CommandLine.arguments.first { $0.hasPrefix("--\(name)=") }.flatMap { Double($0.dropFirst(name.count + 3)) } }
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
        let width: Double = Self.argument("width") ?? (CommandLine.arguments.contains("--wide") ? 1400 : 640)
        let w = SlowWindow(contentRect: NSRect(x: 200 + Double(n) * 350, y: 300, width: width, height: 400), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.title = "Swoopbar test \(name)"
        if let least = Self.argument("least") { w.contentMinSize = NSSize(width: least, height: 300) }
        w.slowness = Self.argument("slow") ?? 0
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
