import AppKit
import SwoopbarCore

/// macOS makes one shared Space of two full-screen ones when a thumbnail is dropped on the other in Mission Control.
/// There is no call for it, so this does the same drag, in some three seconds, while the overview covers it.
@MainActor final class SpacesJoiner {
    enum Outcome: Equatable {
        case joined(space: Int)
        case cancelled
        /// Nothing was dropped. False if the order of the other Spaces may have changed.
        case failed(String, asBefore: Bool)
    }
    /// How long the drag rests and travels. `quick` worked for both halves, side by side and across a third Space; `safe` is slower and worked before it.
    struct Pace {
        var hover = 0.35, press = 0.35, steps = 45
        static let safe = Pace(), quick = Pace(hover: 0.12, press: 0.18, steps: 24)
    }
    var pace = Pace.quick
    /// The half that the dragged window really got.
    private(set) var landed: PairSide?
    private var side = PairSide.right
    private struct Failed: Error { let why: String }
    private struct Cancelled: Error {}

    nonisolated(unsafe) private let spaces: SpaceReader
    private let display: String
    private let bounds: SpacesBar.Box
    private let hands = PointerGuard()
    nonisolated(unsafe) private var isCancelled = false        // only from the main thread, like all of it
    private var isDown = false
    private var pointer: CGPoint?
    private let began = ProcessInfo.processInfo.systemUptime
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    /// Milliseconds from the start to each stage, for the log. Never a name.
    private(set) var stages = ""
    private func stage(_ s: String) { stages += " \(s)=\(Int((now - began) * 1000))" }

    nonisolated init?(spaces: SpaceReader, display: String) {
        guard let n = (NSScreen.with(uuid: display) ?? .underCursor)?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return nil }
        let b = CGDisplayBounds(n)
        self.spaces = spaces; self.display = display
        bounds = .init(x: b.minX, y: b.minY, width: b.width, height: b.height)
    }
    nonisolated func cancel() { isCancelled = true }

    // MARK: Whether this Mac can do it

    /// Mission Control once did not show its thumbnails to Accessibility: not offered again until the next start.
    nonisolated(unsafe) private static var hasNoBar = false
    nonisolated static var isOffered: Bool { toggle != nil && !hasNoBar && AXIsProcessTrusted() }
    /// The same message that Mission Control.app sends. It opens and closes.
    nonisolated(unsafe) static let toggle: (() -> Void)? = {
        typealias Send = @convention(c) (CFString, Int32) -> Int32
        guard let h = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_NOW), let s = dlsym(h, "CoreDockSendNotification") else { return nil }
        let send = unsafeBitCast(s, to: Send.self)
        return { _ = send("com.apple.expose.awake" as CFString, 0) }
    }()

    // MARK: The bar

    private struct Bar { let raw: [SpacesBar.Raw], elements: [AXUIElement] }
    /// nil while Mission Control is closed. Only the bar of this display.
    nonisolated private static func read(_ bounds: SpacesBar.Box) -> Bar? {
        for id in ["com.apple.WindowManager", "com.apple.dock"] {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: id) {
                let root = AXUIElementCreateApplication(app.processIdentifier)
                AXUIElementSetMessagingTimeout(root, 0.4)
                var left = 250, lists: [AXUIElement] = []
                func walk(_ e: AXUIElement, _ depth: Int) {
                    left -= 1
                    guard left > 0, depth < 7 else { return }
                    if WindowRaiser.value(e, kAXIdentifierAttribute) as? String == "mc.spaces.list" { lists.append(e); return }
                    // The Dock's own list of apps is long and has nothing to do with it.
                    if depth == 1, WindowRaiser.value(e, kAXRoleAttribute) as? String == kAXListRole { return }
                    for c in WindowRaiser.value(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] { walk(c, depth + 1) }
                }
                walk(root, 0)
                for l in lists {
                    let all = (WindowRaiser.value(l, kAXChildrenAttribute) as? [AXUIElement] ?? []).compactMap { e in raw(e).map { (e, $0) } }
                    if let x = all.first?.1.position.x, x >= bounds.x, x < bounds.x + bounds.width { return Bar(raw: all.map(\.1), elements: all.map(\.0)) }
                }
            }
        }
        return nil
    }
    nonisolated private static func raw(_ e: AXUIElement) -> SpacesBar.Raw? {
        var p = CGPoint.zero, s = CGSize.zero
        guard let a = WindowRaiser.value(e, kAXPositionAttribute), let b = WindowRaiser.value(e, kAXSizeAttribute), CFGetTypeID(a) == AXValueGetTypeID(), CFGetTypeID(b) == AXValueGetTypeID(),
              AXValueGetValue(a as! AXValue, .cgPoint, &p), AXValueGetValue(b as! AXValue, .cgSize, &s) else { return nil }
        let name = [kAXDescriptionAttribute, kAXTitleAttribute].compactMap { WindowRaiser.value(e, $0) as? String }.joined(separator: " ")
        return .init(name: name, position: .init(x: p.x, y: p.y), width: s.width, height: s.height)
    }
    private func read() async -> Bar? {
        let b = bounds
        return await withCheckedContinuation { c in DispatchQueue.global(qos: .userInitiated).async { c.resume(returning: Self.read(b)) } }
    }
    private func row(_ bar: Bar?) -> [SpacesBar.Thumbnail]? { bar.flatMap { SpacesBar.row($0.raw, in: bounds) } }
    private func pause(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }

    private func open(_ toggle: () -> Void) async throws {
        let from = now
        toggle()
        for n in 0..<50 {
            await pause(0.04); try check()
            if await read() != nil { stage("open"); break }
            // It opens within 0.15 s. If not, the Dock was in another mode, like showing the desktop, and the message only ended that.
            if n == 20 { stage("again"); toggle() }
            if n == 49 { if InstantSpaces.missionControlIsOpen { Self.hasNoBar = true }; throw Failed(why: "no bar") }
        }
        // The bar grows when the pointer comes to the top. Accessibility gives the final places before macOS is done, which took 0.64 to 0.7 s.
        for y in [30.0, 16, 6] { post(.mouseMoved, CGPoint(x: bounds.x + bounds.width / 2, y: bounds.y + y)); await pause(0.02) }
        var last: [SpacesBar.Raw] = [], still = 0
        for _ in 0..<60 {
            await pause(0.05); try check()
            let new = await read()?.raw ?? []
            still = new == last && !new.isEmpty ? still + 1 : 0
            last = new
            if still >= 4, now - from >= 0.85 { stage("still"); return }
        }
        throw Failed(why: "the bar did not settle")
    }
    /// True once it is closed. Closing leads back to the Space where it was opened.
    private func close() async -> Bool {
        func isOpen() async -> Bool { await read() != nil || InstantSpaces.missionControlIsOpen }
        guard await isOpen() else { return true }
        Self.toggle?()
        for _ in 0..<30 { await pause(0.1); if await !isOpen() { stage("closed"); return true } }
        stage("STILLOPEN")
        return false
    }

    // MARK: The pointer

    private static var number = Int64.random(in: 40_000...50_000)       // macOS 27 ties the events of one drag together by it
    private func post(_ t: CGEventType, _ p: CGPoint) {
        if t == .leftMouseDown { Self.number += 1 }
        let old = pointer ?? CGEvent(source: nil)?.location ?? p
        let e = CGEvent(mouseEventSource: PointerGuard.source, mouseType: t, mouseCursorPosition: p, mouseButton: .left)
        e?.flags = []
        e?.setIntegerValueField(.mouseEventDeltaX, value: Int64((p.x - old.x).rounded()))
        e?.setIntegerValueField(.mouseEventDeltaY, value: Int64((p.y - old.y).rounded()))
        e?.setIntegerValueField(.eventSourceUserData, value: PointerGuard.mark)
        if t != .mouseMoved { e?.setIntegerValueField(.mouseEventNumber, value: Self.number); e?.setIntegerValueField(.mouseEventClickState, value: 1) }
        e?.post(tap: .cghidEventTap)
        pointer = p
        if t == .leftMouseDown { isDown = true } else if t == .leftMouseUp { isDown = false }
    }
    /// The pointer is where it was put. A hand on the mouse can only push it away between two steps; each step puts it back.
    private func arrive() async throws {
        guard let p = pointer else { return }
        for _ in 0..<16 {
            try check()
            if let at = CGEvent(source: nil)?.location, hypot(at.x - p.x, at.y - p.y) <= 3 { return }
            post(isDown ? .leftMouseDragged : .mouseMoved, p)
            await pause(0.02)
        }
        throw Failed(why: "the pointer was held elsewhere")
    }
    private func check() throws {
        if isCancelled || hands.clicked { throw Cancelled() }
        if now - began > 12 { throw Failed(why: "time") }
    }
    private static var buttonIsDown: Bool { CGEventSource.buttonState(.combinedSessionState, button: .left) || CGEventSource.buttonState(.hidSystemState, button: .left) }

    // MARK: Joining

    private var order: [Int] { spaces.snapshot(display: display).order }
    /// Both have to be alone in a full-screen Space of this display.
    private func space(_ w: PairWindow) -> Int? {
        spaces.snapshot(display: display).here?.spaces.first { $0.kind == .fullScreen && $0.windows.map(\.id) == [w.id] }?.id
    }
    private func shared(_ a: PairWindow, _ b: PairWindow) -> Int? {
        spaces.snapshot(display: display).all.flatMap(\.spaces).first { s in [a, b].allSatisfy { w in s.windows.contains { $0.id == w.id } } }?.id
    }

    func join(_ a: PairWindow, to b: PairWindow, side: PairSide) async -> Outcome {
        self.side = side
        guard let toggle = Self.toggle else { return .failed("no way to open Mission Control", asBefore: true) }
        // The button that dropped the tile comes up first.
        for _ in 0..<50 where Self.buttonIsDown { await pause(0.02) }
        guard !Self.buttonIsDown else { return .failed("a button is held", asBefore: true) }
        guard await read() == nil, !InstantSpaces.missionControlIsOpen else { return .failed("Mission Control is open", asBefore: true) }
        guard let sa = space(a), let sb = space(b) else { return .failed("not two full-screen Spaces", asBefore: true) }
        let before = order, home = CGEvent(source: nil)?.location
        hands.start()
        // Without it a click would go to Mission Control instead of stopping this.
        guard hands.isHolding else { return .failed("no hold on the mouse", asBefore: true) }
        defer {
            hands.stop()
            if hands.moves > 0 { stages += " handmoves(\(hands.moves))" }
            if let home { CGWarpMouseCursorPosition(home); CGAssociateMouseAndMouseCursorPosition(1) }
        }
        do {
            try await open(toggle)
            try await drag(sa, onto: sb)
            stage("dropped")
            for _ in 0..<50 where shared(a, b) == nil { await pause(0.04) }
            guard let space = shared(a, b) else { throw Failed(why: "dropped, still two Spaces") }
            stage("joined")
            await go(to: space)
            landed = half(a)
            stages += " side(wanted \(side), got \(landed.map { "\($0)" } ?? "?"))"
            if !SpacesBar.othersKept(before, order, except: [sa, sb, space]) { stages += " ORDERCHANGED" }
            return .joined(space: space)
        } catch {
            let closed = await close()
            // macOS was only slow with it.
            if let space = shared(a, b) { stage("late"); return .joined(space: space) }
            let kept = closed && order == before
            if error is Cancelled { stage("cancelled"); if kept { return .cancelled } }
            return .failed((error as? Failed)?.why ?? "cancelled", asBefore: kept)
        }
    }

    private func drag(_ sa: Int, onto sb: Int) async throws {
        guard let bar = await read(), let first = row(bar) else { throw Failed(why: "the row is not where it should be") }
        let s = spaces.snapshot(display: display), ids = s.order, names = first.map(\.name)
        let apps = ids.map { id in s.here?.spaces.first { $0.id == id }?.windows.compactMap { NSRunningApplication(processIdentifier: $0.pid)?.localizedName } ?? [] }
        if let doubt = SpacesBar.doubt(names: names, apps: apps) { throw Failed(why: doubt) }
        guard let i = ids.firstIndex(of: sa), let j = ids.firstIndex(of: sb), zip(first, first.dropFirst()).allSatisfy({ $0.box.x < $1.box.x }) else { throw Failed(why: "not in the row") }
        guard SpacesBar.canGrab(first[i].box, in: bounds), SpacesBar.canGrab(first[j].box, in: bounds) else { throw Failed(why: "a thumbnail is not in reach") }
        stage("row(\(i)->\(j) of \(ids.count), \(Int(first[i].box.width))x\(Int(first[i].box.height)))")

        let start = CGPoint(SpacesBar.middle(first[i].box))
        post(.mouseMoved, CGPoint(x: start.x, y: start.y - 6)); await pause(0.05)
        post(.mouseMoved, start); await pause(pace.hover); try await arrive()
        // It could have grown or moved when the pointer came.
        guard let again = row(await read()), again.count == first.count, again[i] == first[i], !Self.buttonIsDown else { throw Failed(why: "the thumbnail moved") }
        try check()
        post(.leftMouseDown, start)
        do {
            await pause(pace.press)
            for p in SpacesBar.path(from: first[i].box, to: first[j].box, side: side, steps: pace.steps) { try check(); post(.leftMouseDragged, CGPoint(p)); await pause(0.016) }
            stage("there")
            try await rest(on: sb, dragging: sa, before: names, pair: (i, j))
            post(.leftMouseUp, pointer ?? start)
        } catch {
            // Back to its own place and let go there. If the bar is gone, the drag is over anyway.
            if await read() != nil, let from = pointer {
                for n in 1...12 { let t = Double(n) / 12; post(.leftMouseDragged, CGPoint(x: from.x + (start.x - from.x) * t, y: from.y + (start.y - from.y) * t)); await pause(0.016) }
                await pause(0.12)
            }
            post(.leftMouseUp, pointer ?? start)
            await pause(0.3)
            throw error
        }
    }
    /// Stays on the other thumbnail, also when it makes room, until macOS shows that it would join them: then that one gets a new name.
    private func rest(on sb: Int, dragging sa: Int, before: [String], pair: (Int, Int)) async throws {
        let from = now
        var good = 0, why = "macOS did not offer it", moved = 0
        while now - from < 2.5 {
            try check()
            let ids = order
            guard let thumbnails = row(await read()) else { throw Failed(why: "the bar was gone before the drop") }
            guard let p = pointer, let a = ids.firstIndex(of: sa), let b = ids.firstIndex(of: sb), thumbnails.indices.contains(b) else { throw Failed(why: "a Space is gone") }
            let at = SpacesBar.Point(x: p.x, y: p.y), aim = SpacesBar.spot(thumbnails[b].box, side), next = SpacesBar.follow(at, to: aim, limit: 24)
            let away = abs(aim.x - at.x) > 3
            if away { moved += 1; good = 0 }
            // One point to and fro, as a resting hand does.
            post(.leftMouseDragged, away ? CGPoint(next) : CGPoint(x: aim.x + (at.x > aim.x ? 0 : 1), y: aim.y))
            if !away {
                let no = SpacesBar.objection(before: before, pair: pair, now: thumbnails, a: a, b: b, x: at.x)
                let offered = thumbnails[b].name != before[pair.1] && !thumbnails[b].name.isEmpty
                if let no { why = no }
                good = no == nil && offered ? good + 1 : 0
                if good >= 3 {
                    try await arrive()
                    let said = SpacesBar.isNamedFirst(before[pair.0], before: before[pair.1], in: thumbnails[b].name)
                    stages += " followed(\(moved)) named(\(said.map { $0 ? "dragged first" : "dragged second" } ?? "?"))"
                    return
                }
            }
            await pause(0.02)
        }
        throw Failed(why: why)
    }
#if DEBUG       // not proven yet, so only for the test
    // MARK: Carrying a full-screen Space to another display

    /// The thumbnail goes from the bar of this display to a free place in the bar of the other, so the app stays in full screen.
    /// `name` has to be in the name of its thumbnail and of no other.
    func carry(window: Int, named name: String, to target: String) async -> Outcome {
        guard let toggle = Self.toggle, let n = NSScreen.with(uuid: target)?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return .failed("no way", asBefore: true) }
        let r = CGDisplayBounds(n), there = SpacesBar.Box(x: r.minX, y: r.minY, width: r.width, height: r.height)
        func list() -> [Int] { spaces.snapshot(display: display).all.first { $0.display == target }?.spaces.map(\.id) ?? [] }
        func arrived() -> Int? { spaces.snapshot(display: display).all.first { $0.display == target }?.spaces.first { $0.windows.contains { $0.id == window } }?.id }
        for _ in 0..<50 where Self.buttonIsDown { await pause(0.02) }
        guard !Self.buttonIsDown, await read() == nil, !InstantSpaces.missionControlIsOpen else { return .failed("a button is held or Mission Control is open", asBefore: true) }
        guard let own = spaces.snapshot(display: display).here?.spaces.first(where: { $0.kind == .fullScreen && $0.windows.map(\.id) == [window] })?.id else { return .failed("not alone in a full-screen Space", asBefore: true) }
        let before = order, beforeThere = list(), home = CGEvent(source: nil)?.location
        hands.start()
        guard hands.isHolding else { return .failed("no hold on the mouse", asBefore: true) }
        defer {
            hands.stop()
            if hands.moves > 0 { stages += " handmoves(\(hands.moves))" }
            if let home { CGWarpMouseCursorPosition(home); CGAssociateMouseAndMouseCursorPosition(1) }
        }
        do {
            try await open(toggle)
            try await lift(own, name, onto: there, beforeThere.count)
            stage("dropped")
            for _ in 0..<50 where arrived() == nil { await pause(0.04) }
            guard let space = arrived() else { throw Failed(why: "dropped, still on its display") }
            stage("moved")
            stages += space == own ? " sameSpace" : " newSpace"
            // Its thumbnail leads there, once the bar has all of them.
            for _ in 0..<12 {
                let ids = list()
                if let i = ids.firstIndex(of: space), let bar = await read(there), bar.elements.count == ids.count {
                    nonisolated(unsafe) let e = bar.elements[i]
                    let ok = await withCheckedContinuation { c in DispatchQueue.global().async { c.resume(returning: AXUIElementPerformAction(e, kAXPressAction as CFString) == .success) } }
                    stages += ok ? " pressed" : " notpressed"
                    break
                }
                await pause(0.05)
            }
            for _ in 0..<30 { if await read() == nil { break }; await pause(0.04) }
            _ = await close()
            stage("left")
            return .joined(space: space)
        } catch {
            let closed = await close()
            if let space = arrived() { stage("late"); return .joined(space: space) }
            let kept = closed && order == before && list() == beforeThere
            if error is Cancelled { stage("cancelled"); if kept { return .cancelled } }
            return .failed((error as? Failed)?.why ?? "cancelled", asBefore: kept)
        }
    }
    private func read(_ b: SpacesBar.Box) async -> Bar? {
        await withCheckedContinuation { c in DispatchQueue.global(qos: .userInitiated).async { c.resume(returning: Self.read(b)) } }
    }
    private func lift(_ own: Int, _ name: String, onto there: SpacesBar.Box, _ count: Int) async throws {
        guard let bar = await read(), let first = row(bar), let raw = bar.raw.first else { throw Failed(why: "the row is not where it should be") }
        let s = spaces.snapshot(display: display), ids = s.order, names = first.map(\.name)
        let apps = ids.map { id in s.here?.spaces.first { $0.id == id }?.windows.compactMap { NSRunningApplication(processIdentifier: $0.pid)?.localizedName } ?? [] }
        if let doubt = SpacesBar.doubt(names: names, apps: apps) { throw Failed(why: doubt) }
        // Certain only if its place and its name say the same, and no other has that name.
        guard let i = ids.firstIndex(of: own), names.indices.filter({ names[$0].contains(name) }) == [i] else { throw Failed(why: "its thumbnail is not certain") }
        guard SpacesBar.canGrab(first[i].box, in: bounds) else { throw Failed(why: "the thumbnail is not in reach") }
        let share = abs(first[0].box.x - raw.position.x) < 1 ? 0 : 0.5        // whether a position is the corner or the middle
        func other() async -> [SpacesBar.Thumbnail]? {
            await read(there)?.raw.map { r in .init(name: r.name, box: .init(x: r.position.x - r.width * share, y: r.position.y - r.height * share, width: r.width, height: r.height)) }
        }
        let otherFirst = await other()
        stages += " bars(\(ids.count) here, \(otherFirst.map { "\($0.count)" } ?? "none") there, \(otherFirst?.first.map { "\(Int($0.box.width))x\(Int($0.box.height)) at y \(Int($0.box.y - there.y))" } ?? "-"))"
        guard otherFirst == nil || otherFirst?.count == count else { throw Failed(why: "the other bar does not fit its Spaces") }

        let start = SpacesBar.middle(first[i].box), wait = SpacesBar.Point(x: there.x + there.width - 150, y: there.y + 60)
        let open = otherFirst.flatMap { t in t.allSatisfy { SpacesBar.canGrab($0.box, in: there) } ? SpacesBar.landing(t, in: there) : nil }
        guard let way = SpacesBar.way(from: start, on: bounds, to: open ?? wait, on: there) else { throw Failed(why: "the displays do not touch") }
        post(.mouseMoved, CGPoint(x: start.x, y: start.y - 6)); await pause(0.05)
        post(.mouseMoved, CGPoint(start)); await pause(pace.hover); try await arrive()
        guard let again = row(await read()), again.count == first.count, again[i] == first[i], !Self.buttonIsDown else { throw Failed(why: "the thumbnail moved") }
        try check()
        post(.leftMouseDown, CGPoint(start))
        do {
            await pause(pace.press)
            for p in way { try check(); post(.leftMouseDragged, CGPoint(p)); await pause(0.016) }
            try await arrive()
            stage("there")
            try await settle(otherFirst?.map(\.name), count, there, other)
            post(.leftMouseUp, pointer ?? CGPoint(start))
        } catch {
            // Back the same way and let go on its own place.
            for p in way.reversed() + [start] { post(.leftMouseDragged, CGPoint(p)); await pause(0.012) }
            await pause(0.15)
            post(.leftMouseUp, CGPoint(start))
            await pause(0.3)
            throw error
        }
    }
    /// Waits over the free place until the other bar is open and rests, with all its thumbnails as before and none under the pointer.
    private func settle(_ known: [String]?, _ count: Int, _ there: SpacesBar.Box, _ other: () async -> [SpacesBar.Thumbnail]?) async throws {
        let from = now
        var names = known, last: [SpacesBar.Thumbnail] = [], good = 0, why = "the other bar did not open", seen = 0
        while now - from < 3 {
            try check()
            guard let row = await other(), let p = pointer else { good = 0; await pause(0.03); continue }
            if names == nil, row.count == count { names = row.map(\.name) }
            seen = max(seen, row.count)
            let at = SpacesBar.Point(x: p.x, y: p.y)
            var next = at
            if !row.allSatisfy({ SpacesBar.canGrab($0.box, in: there) }) { why = "the other bar stayed closed"; good = 0 }
            else if let names, let old = SpacesBar.residents(names, in: row) {
                if let aim = SpacesBar.landing(old, in: there) {
                    next = SpacesBar.follow(at, to: aim, limit: 40)
                    let clear = !old.contains { $0.box.covers(x: at.x, margin: 12) }
                    good = next == aim && abs(aim.x - at.x) < 3 && clear && row == last ? good + 1 : 0
                    why = "it did not rest on a free place"
                } else { why = "no free place in the other bar"; good = 0 }
            } else { why = "the other bar changed"; good = 0 }
            last = row
            // One point to and fro, as a resting hand does.
            post(.leftMouseDragged, CGPoint(x: next.x + (good % 2 == 1 ? 1 : 0), y: next.y))
            if good >= 4 {
                try await arrive()
                stages += " ready(\(seen) thumbnails, \(Int(row[0].box.width))x\(Int(row[0].box.height)))"
                stage("rested")
                return
            }
            await pause(0.02)
        }
        stages += " saw(\(seen))"
        throw Failed(why: why)
    }
#endif
    /// Its thumbnail leads there. Otherwise closing does, if it was opened from one of the two.
    private func go(to space: Int) async {
        let ids = order
        if let place = ids.firstIndex(of: space), let bar = await read(), bar.elements.count == ids.count {
            nonisolated(unsafe) let e = bar.elements[place]
            _ = await withCheckedContinuation { c in DispatchQueue.global().async { c.resume(returning: AXUIElementPerformAction(e, kAXPressAction as CFString).rawValue) } }
        }
        for _ in 0..<30 { if await read() == nil { break }; await pause(0.04) }
        _ = await close()
        // macOS's own animation goes on for a moment. The caller waits a little more until the Space stays.
        await pause(0.25)
        stage("left")
    }
    private func half(_ w: PairWindow) -> PairSide? {
        guard let b = (CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(w.id)) as? [[String: Any]])?.first?[kCGWindowBounds as String] as? [String: Double],
              let x = b["X"], let width = b["Width"], width < bounds.width * 0.95 else { return nil }
        return x + width / 2 < bounds.x + bounds.width / 2 ? .left : .right
    }
}

private extension CGPoint { init(_ p: SpacesBar.Point) { self.init(x: p.x, y: p.y) } }

/// Keeps the hand off the mouse for the few seconds of the drag: moves are swallowed, and a click means stop. Knows nothing about keys.
/// If macOS takes it away on the way, each step of the drag still says where the pointer is.
final class PointerGuard {
    static let mark: Int64 = 0x53_57_4F_4F_50
    static let source: CGEventSource? = {
        let s = CGEventSource(stateID: .hidSystemState)
        s?.localEventsSuppressionInterval = 0
        return s
    }()
    private let lock = NSLock()
    private var _clicked = false, _moves = 0
    private var tap: CFMachPort?, loop: CFRunLoop?
    var clicked: Bool { lock.withLock { _clicked } }
    var moves: Int { lock.withLock { _moves } }
    var isHolding: Bool { tap != nil }

    func start() {
        let kinds: [CGEventType] = [.mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .rightMouseDragged, .scrollWheel]
        let mask = kinds.reduce(CGEventMask(0)) { $0 | 1 << CGEventMask($1.rawValue) }
        for place in [CGEventTapLocation.cghidEventTap, .cgSessionEventTap] where tap == nil {
            tap = CGEvent.tapCreate(tap: place, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, me in
                guard let me, event.getIntegerValueField(.eventSourceUserData) != PointerGuard.mark else { return Unmanaged.passUnretained(event) }
                return Unmanaged<PointerGuard>.fromOpaque(me).takeUnretainedValue().swallow(type) ? nil : Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        }
        guard let tap else { return }
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in
            let s = CFMachPortCreateRunLoopSource(nil, tap, 0)
            loop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(loop, s, .commonModes)
            ready.signal()
            CFRunLoopRun()
        }
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
    }
    private func swallow(_ t: CGEventType) -> Bool {
        lock.withLock {
            switch t {
            case .leftMouseDown, .rightMouseDown: _clicked = true
            case .mouseMoved, .leftMouseDragged, .rightMouseDragged: _moves += 1
            case .leftMouseUp, .rightMouseUp, .scrollWheel: break
            default: return false          // macOS took the tap away because it was slow: then the hand is free
            }
            return true
        }
    }
    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let loop { CFRunLoopStop(loop) }
        tap = nil; loop = nil
    }
}
