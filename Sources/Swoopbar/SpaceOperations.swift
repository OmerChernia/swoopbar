import AppKit
import SwoopbarCore

/// The window manager takes requests about Spaces as objects of SkyLight. They are not documented; their shapes were read from the classes
/// on macOS 27.2. Each is looked up when it is needed and compared with what is expected, so a macOS without them only means: not there.
/// No request gives an answer. Whoever sends one looks at the Spaces afterwards.
enum SpaceOperations {
    private final class Kind {
        let make: IMP, type: NSObject.Type, create: Selector
        init?(_ name: String, _ create: String, _ shape: String) {
            _ = SpaceOperations.library
            self.create = NSSelectorFromString(create)
            guard let c = NSClassFromString(name) as? NSObject.Type, c.instancesRespond(to: SpaceOperations.perform),
                  let m = class_getInstanceMethod(c, self.create), let t = method_getTypeEncoding(m), String(cString: t) == shape else { return nil }
            type = c; make = method_getImplementation(m)
        }
        /// init takes over the object that it is given and returns one that is ours.
        func object(_ call: (IMP, Unmanaged<AnyObject>, Selector) -> Unmanaged<AnyObject>?) -> NSObject? {
            guard let blank = class_createInstance(type, 0) as AnyObject? else { return nil }
            return call(make, Unmanaged.passRetained(blank), create)?.takeRetainedValue() as? NSObject
        }
    }
    private static let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    private static let perform = NSSelectorFromString("performWithWMBridgeDelegate")
    nonisolated(unsafe) private static let mover = Kind("SLSBridgedMoveManagedSpaceToDisplayIndexOperation", "initWithSpaceID:displayIdentifier:index:", "@36@0:8Q16@24I32")

    static var canMove: Bool { mover != nil }
    private static func moving(_ space: Int, _ display: String, _ index: Int) -> NSObject? {
        guard space > 0, index >= 0, index < 1000 else { return nil }
        return mover?.object { f, o, s in
            typealias Make = @convention(c) (Unmanaged<AnyObject>, Selector, UInt64, NSString, UInt32) -> Unmanaged<AnyObject>?
            return unsafeBitCast(f, to: Make.self)(o, s, UInt64(space), display as NSString, UInt32(index))
        }
    }
    /// Asks for a Space to go to a place in the list of a display. False if this macOS has no such request.
    @MainActor static func move(_ space: Int, to display: String, at index: Int) -> Bool {
        guard let o = moving(space, display, index) else { return false }
        _ = o.perform(perform)
        return true
    }

    nonisolated(unsafe) private static let joiner = Kind("SLSBridgedSpaceTileMoveToSpaceAtIndexOperation", "initWithTileID:parentID:index:", "@40@0:8Q16Q24Q32")
    static var canJoin: Bool { joiner != nil }
    private static func joining(_ tile: Int, _ space: Int, _ index: Int) -> NSObject? {
        guard tile > 0, space > 0, (0...1).contains(index) else { return nil }
        return joiner?.object { f, o, s in
            typealias Make = @convention(c) (Unmanaged<AnyObject>, Selector, UInt64, UInt64, UInt64) -> Unmanaged<AnyObject>?
            return unsafeBitCast(f, to: Make.self)(o, s, UInt64(tile), UInt64(space), UInt64(index))
        }
    }
    /// Asks for a tile, which is the place of one window in a full-screen Space, to go to another full-screen Space.
    @MainActor static func join(_ tile: Int, into space: Int, at index: Int) -> Bool {
        guard let o = joining(tile, space, index) else { return false }
        _ = o.perform(perform)
        return true
    }
    nonisolated(unsafe) private static let remover = Kind("SLSBridgedSpaceDestroyOperation", "initWithSpaceID:", "@24@0:8Q16")
    static var canRemove: Bool { remover != nil }
    private static func removing(_ space: Int) -> NSObject? {
        guard space > 0 else { return nil }
        return remover?.object { f, o, s in
            typealias Make = @convention(c) (Unmanaged<AnyObject>, Selector, UInt64) -> Unmanaged<AnyObject>?
            return unsafeBitCast(f, to: Make.self)(o, s, UInt64(space))
        }
    }
    /// Asks for an empty full-screen Space to go, as macOS does itself 0.1 s after a join. Refused here if it shows or holds anything.
    @MainActor static func removeEmpty(_ space: Int, _ spaces: SpaceReader) -> Bool {
        guard SpaceJoin.canRemove(space, spaces.snapshot(display: nil).all, spaces.tiles()), let o = removing(space) else { return false }
        _ = o.perform(perform)
        return true
    }
    nonisolated(unsafe) private static let sharer = Kind("SLSBridgedSpaceClientDrivenMoveSpacersToPointOperation", "initWithDrivingSpaceID:verticalIndex:horizontalIndex:point:options:", "@64@0:8Q16Q24Q32{CGPoint=dd}40Q56")
    private static func sharing(_ space: Int, _ x: CGFloat, _ y: CGFloat) -> NSObject? {
        guard space > 0, x.isFinite, y != 0 else { return nil }        // both 0 means no point
        return sharer?.object { f, o, s in
            typealias Make = @convention(c) (Unmanaged<AnyObject>, Selector, UInt64, UInt64, UInt64, CGPoint, UInt64) -> Unmanaged<AnyObject>?
            return unsafeBitCast(f, to: Make.self)(o, s, UInt64(space), 1, 0, CGPoint(x: x, y: y), 0)
        }
    }
    /// Asks for the line between the two tiles of a full-screen Space to go to this place, given like the places of the tiles. macOS keeps to
    /// the least width of each app. The request can name a tile whose app moves the line. Then macOS tells only the other app its new size,
    /// and the first window keeps the old one, as a test showed. So this names the Space, and both apps are told.
    @MainActor static func share(_ space: Int, at x: CGFloat, _ y: CGFloat) -> Bool {
        guard let o = sharing(space, x, y) else { return false }
        _ = o.perform(perform)
        return true
    }
#if DEBUG
    /// The request that tells only one of the two apps. Makes the fault that the ways below it are for.
    nonisolated(unsafe) private static let lagger = Kind("SLSBridgedTileSpaceMoveSpacersForSizeOperation", "initWithTileSpaceID:size:", "@40@0:8Q16{CGSize=dd}24")
    @MainActor static func shareBadly(_ tile: Int, _ size: CGSize) {
        guard tile > 0, size.width > 100, let o = lagger?.object({ f, o, s in
            typealias Make = @convention(c) (Unmanaged<AnyObject>, Selector, UInt64, CGSize) -> Unmanaged<AnyObject>?
            return unsafeBitCast(f, to: Make.self)(o, s, UInt64(tile), size)
        }) else { return }
        _ = o.perform(perform)
    }
    /// Makes each kind and reads it back, without asking for anything.
    static var isReadBack: Bool {
        (0..<50).allSatisfy { n in
            guard let a = moving(4000 + n, "no display", 3), let b = joining(5000 + n, 6000 + n, 1), let c = removing(7000 + n), let d = sharing(8000 + n, CGFloat(n - 1500), 900) else { return false }
            return c.value(forKey: "spaceID") as? Int == 7000 + n && d.value(forKey: "drivingSpaceID") as? Int == 8000 + n && d.value(forKey: "verticalIndex") as? Int == 1
                && d.value(forKey: "horizontalIndex") as? Int == 0 && d.value(forKey: "options") as? Int == 0 && (d.value(forKey: "point") as? NSValue)?.pointValue == CGPoint(x: n - 1500, y: 900) && a.value(forKey: "spaceID") as? Int == 4000 + n && a.value(forKey: "displayIdentifier") as? String == "no display" && a.value(forKey: "index") as? Int == 3
                && b.value(forKey: "tileID") as? Int == 5000 + n && b.value(forKey: "parentID") as? Int == 6000 + n && b.value(forKey: "index") as? Int == 1
        }
    }
#endif
}

/// Takes a full-screen Space to another display in one step. Checked by what macOS shows afterwards; if that is not right, it goes back,
/// and this way is not tried again until the next start.
@MainActor final class SpaceCarrier {
    enum Outcome: Equatable { case done, refused }
    nonisolated(unsafe) private static var wasRefused = false        // only from the main thread
    nonisolated static var isOffered: Bool { SpaceOperations.canMove && !wasRefused }
    private let maker: FullScreenMaker, spaces: SpaceReader
    private let began = ProcessInfo.processInfo.systemUptime
    /// Milliseconds to each stage, for the log.
    private(set) var stages = ""
    private func stage(_ s: String) { stages += " \(s)=\(Int((ProcessInfo.processInfo.systemUptime - began) * 1000))" }

    init(maker: FullScreenMaker, spaces: SpaceReader) { self.maker = maker; self.spaces = spaces }

    /// Afterwards the Space shows on `target`, or everything is as before. `back` is what `source` shows instead, if it showed this one;
    /// it goes there first, or macOS would choose.
    func carry(_ space: Int, from source: String, to target: String, after left: Int? = nil, before right: Int? = nil, back: Int? = nil) async -> Outcome {
        func all() -> [DisplaySpaces] { spaces.snapshot(display: source).all }
        func list(_ d: String) -> DisplaySpaces? { all().first { $0.display == d } }
        let before = all()
        guard let a = Self.bounds(source), let b = Self.bounds(target), let own = list(source)?.spaces, let place = own.firstIndex(where: { $0.id == space }), own[place].kind == .fullScreen,
              let ids = list(target)?.spaces.map(\.id) else { return .refused }
        let windows = own[place].windows.map(\.id), old = windows.compactMap(WindowMover.bounds), wasShown = list(source)?.current == space
        guard !windows.isEmpty, old.count == windows.count else { return .refused }
        let index = SpaceMove.index(after: left, before: right, in: ids)
        if wasShown, let back, back != space, own.contains(where: { $0.id == back }) { stage(await maker.go(back, on: source) ? "back" : "notback") }
        func showAgain() async { if wasShown, list(source)?.current != space { _ = await maker.go(space, on: source) } }
        guard SpaceOperations.move(space, to: target, at: index) else { await showAgain(); return .refused }
        // It took under 60 ms.
        guard await maker.wait(0.7, { SpaceMove.isThere(space, on: target, in: all()) }) else { stage("refused"); Self.wasRefused = true; await showAgain(); return .refused }
        stage("moved")
        let landed = list(target)?.spaces.firstIndex { $0.id == space } ?? -1
        if landed != index { stages += " index(\(landed) for \(index))" }
        if !SpaceMove.othersKept(before, all(), except: [space]) { stages += " OTHERSCHANGED"; Self.wasRefused = true }
        if list(target)?.current != space { _ = await maker.go(space, on: target); stage("shown") }
        if wasShown, let back, list(source)?.current != back, list(source)?.spaces.contains(where: { $0.id == back }) == true { stage(await maker.go(back, on: source) ? "backlate" : "notback") }
        // The size comes a moment later, and only then is it right for its new display.
        if await maker.wait(1, { SpaceMove.fits(old, on: a, windows.compactMap(WindowMover.bounds), on: b) }) { stage("fits"); return .done }
        stage("SIZE"); Self.wasRefused = true
        guard SpaceOperations.move(space, to: source, at: place), await maker.wait(0.7, { SpaceMove.isThere(space, on: source, in: all()) }) else { return .done }
        await showAgain()
        stage("returned")
        return .refused
    }
    private static func bounds(_ display: String) -> CGRect? {
        (NSScreen.with(uuid: display)?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID).map(CGDisplayBounds)
    }
}

/// Makes one shared Space of two full-screen ones on the same display, in a few steps that take well under a second. The end is checked
/// by what macOS shows; if that is not right, the window goes back to its own Space, and this way is not tried again until the next start.
@MainActor final class SpaceFuser {
    enum Outcome: Equatable {
        case joined(space: Int)
        /// As before.
        case refused
        /// Not joined, and not as before.
        case stuck
    }
    nonisolated(unsafe) private static var wasRefused = false        // only from the main thread
    nonisolated static var isOffered: Bool { SpaceOperations.canJoin && SpaceOperations.canRemove && !wasRefused }
#if DEBUG
    /// Tests can have only one of the ways to equal halves, 0 for all, or have macOS refuse.
    nonisolated(unsafe) static var onlyWay = 0, refuses = false
    static func forget() { onlyWay = 0; refuses = false; wasRefused = false }
    private static func tries(_ way: Int) -> Bool { onlyWay == 0 || onlyWay == way }
#else
    private static func tries(_ way: Int) -> Bool { true }
#endif
    private let maker: FullScreenMaker, spaces: SpaceReader
    private let began = ProcessInfo.processInfo.systemUptime
    /// Milliseconds to each stage, for the log.
    private(set) var stages = ""
    private func stage(_ s: String) { stages += " \(s)=\(Int((ProcessInfo.processInfo.systemUptime - began) * 1000))" }

    init(maker: FullScreenMaker, spaces: SpaceReader) { self.maker = maker; self.spaces = spaces }

    /// Each has to be alone in a full-screen Space of `display`. Afterwards the shared Space, which is that of `b`, shows.
    func join(_ a: PairWindow, to b: PairWindow, side: PairSide, on display: String) async -> Outcome {
        func all() -> [DisplaySpaces] { spaces.snapshot(display: display).all }
        func here() -> DisplaySpaces? { all().first { $0.display == display } }
        func alone(_ w: PairWindow) -> Int? { here()?.spaces.first { $0.kind == .fullScreen && $0.windows.map(\.id) == [w.id] }?.id }
        let before = all()
        guard maker.canGo, a.id != b.id, let old = alone(a), let space = alone(b), old != space, let tile = spaces.tiles().first(where: { $0.window == a.id && $0.space == old })?.id else { return .refused }
        func pair() -> [SpaceTile]? { SpaceJoin.pair(a.id, b.id, in: space, spaces.tiles()) }
        func isOldGone() -> Bool { !all().flatMap(\.spaces).contains { $0.id == old } }
        /// The window has its own Space again, whatever went wrong.
        func giveUp(_ why: String) async -> Outcome {
            stage(why)
            Self.wasRefused = true
            if spaces.tiles().first(where: { $0.id == tile })?.space != old { _ = SpaceOperations.join(tile, into: old, at: 0) }
            let isBack = await maker.wait(1.2) { alone(a) == old && alone(b) == space }
            stage(isBack ? "returned" : "NOTRETURNED")
            return isBack ? .refused : .stuck
        }
#if DEBUG
        if Self.refuses { return await giveUp("askedfornothing") }
#endif
        guard SpaceOperations.join(tile, into: space, at: side == .left ? 0 : 1) else { return .refused }
        // It took some 50 ms.
        guard await maker.wait(0.7, { pair().flatMap { SpaceJoin.side(of: a.id, $0) } != nil }) else { return await giveUp("notjoined") }
        stage("joined")
        guard pair().flatMap({ SpaceJoin.side(of: a.id, $0) }) == side else { return await giveUp("WRONGSIDE") }
        if here()?.current != space { _ = await maker.go(space, on: display); stage("shown") }
        guard await maker.wait(0.5, { here()?.current == space }) else { return await giveUp("notshown") }
        // macOS takes the empty Space away itself after a join in Mission Control, 0.1 s later. After a request it stays.
        if await maker.wait(0.4, isOldGone) { stage("oldgone") } else {
            guard SpaceOperations.removeEmpty(old, spaces), await maker.wait(1.2, isOldGone) else { return await giveUp("oldstayed") }
            stage("oldremoved")
        }
        // From here on there is no way back, and none is needed.
        if !SpaceMove.othersKept(before, all(), except: [old, space]) { stages += " OTHERSCHANGED"; Self.wasRefused = true }
        guard let p = pair() else { stage("GONE"); return .stuck }
        await share(space, p, a, b)
        return .joined(space: space)
    }

    /// Equal halves after a join by hand. Where macOS refuses requests, it asks once, and the screen stays shared as macOS did it.
    func even(_ a: PairWindow, _ b: PairWindow, in space: Int) async {
        func pair() -> [SpaceTile]? { SpaceJoin.pair(a.id, b.id, in: space, spaces.tiles()) }
        guard let p = pair(), SpaceJoin.halves(p) == .uneven else { return }
        guard SpaceOperations.share(space, at: p[0].x + SpaceJoin.half(p), max(1, p[0].height / 2)),
              await maker.wait(0.5, { pair().map { abs($0[0].width - p[0].width) > 3 } == true }) else { stage("staysuneven"); return }
        await share(space, p, a, b)
    }

    /// Gives both the same width if macOS did not. A window may miss its new size, so that the two overlap or leave a gap; that must not stay.
    /// Each way is tried only if the one before did not do it. If none does, the line goes back to where macOS had put it.
    private func share(_ space: Int, _ first: [SpaceTile], _ a: PairWindow, _ b: PairWindow) async {
        func pair() -> [SpaceTile] { SpaceJoin.pair(a.id, b.id, in: space, spaces.tiles()) ?? [] }
        func frames() -> [CGRect] { pair().compactMap { WindowMover.bounds($0.window) } }
        func isRight() -> Bool { SpaceJoin.follow(pair(), frames()) }
        func note(_ s: String) {
            stage(s)
            stages += "(\(pair().map { "\(Int($0.width))" }.joined(separator: "+")) \(SpaceJoin.halves(pair())), windows \(frames().map { "\(Int($0.minX)):\(Int($0.width))" }.joined(separator: " ")))"
        }
        let y = max(1, first[0].height / 2)
        func line(_ x: Double) -> Bool { SpaceOperations.share(space, at: x, y) }
        func isGood() -> Bool { SpaceJoin.halves(pair()) != .uneven && isRight() }
#if DEBUG
        // macOS remembers equal halves for a while, so the test makes them unequal again.
        var first = first
        if Self.onlyWay > 2 { _ = line(first[0].x + SpaceJoin.half(first) * 1.5); await maker.pause(0.8); first = pair() }
        guard first.count == 2 else { return }
#endif
        guard SpaceJoin.halves(first) == .uneven else {
            note(await maker.wait(1.5, isRight) ? "fits" : "SIZE")
            return
        }
        note("uneven")
        let middle = first[0].x + SpaceJoin.half(first), old = first[0].x + first[0].width
#if DEBUG
        if Self.onlyWay > 2 { SpaceOperations.shareBadly(first[0].id, CGSize(width: middle - first[0].x, height: first[0].height)); await maker.pause(0.6); note("lagging") }
#endif
        if Self.tries(1), line(middle), await maker.wait(1.2, isGood) { note("fits"); return }
        note("line")
        // Every move of the line tells the apps their sizes again.
        if Self.tries(2), line(middle + 40) {
            await maker.pause(0.2)
            if line(middle), await maker.wait(1, isGood) { note("fits"); return }
        }
        note("nudged")
        if Self.tries(3), SpaceJoin.halves(pair()) != .uneven {
            for t in pair() {
                guard let now = WindowMover.bounds(t.window), !SpaceJoin.follow([t], [now]), let w = [a, b].first(where: { $0.id == t.window }) else { continue }
                await maker.ax {
                    guard let e = FullScreenMaker.windows(w.pid, fullScreen: true).first(where: { FullScreenMaker.number($0) == w.id }) else { return }
                    var p = CGPoint(x: t.x, y: now.minY), size = CGSize(width: t.width, height: now.height)
                    if let v = AXValueCreate(.cgPoint, &p) { AXUIElementSetAttributeValue(e, kAXPositionAttribute as CFString, v) }
                    if let v = AXValueCreate(.cgSize, &size) { AXUIElementSetAttributeValue(e, kAXSizeAttribute as CFString, v) }
                }
            }
            if await maker.wait(0.8, isGood) { note("fits"); return }
            note("set")
        }
        _ = line(old)
        note(await maker.wait(1.2, isRight) ? "lineback" : "SIZE")
    }
}
