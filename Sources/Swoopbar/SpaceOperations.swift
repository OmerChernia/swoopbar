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

#if DEBUG       // joining this way is not proven yet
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
    private static func removing(_ space: Int) -> NSObject? {
        guard space > 0 else { return nil }
        return remover?.object { f, o, s in
            typealias Make = @convention(c) (Unmanaged<AnyObject>, Selector, UInt64) -> Unmanaged<AnyObject>?
            return unsafeBitCast(f, to: Make.self)(o, s, UInt64(space))
        }
    }
    /// Asks for an empty full-screen Space to go, as macOS does itself 0.1 s after a join. Refused here if it shows or holds anything.
    @MainActor static func removeEmpty(_ space: Int, _ spaces: SpaceReader) -> Bool {
        let all = spaces.snapshot(display: nil).all
        guard let s = all.flatMap(\.spaces).first(where: { $0.id == space }), s.kind == .fullScreen, s.windows.isEmpty, !all.contains(where: { $0.current == space }),
              !spaces.tiles().contains(where: { $0.space == space }), let o = removing(space) else { return false }
        _ = o.perform(perform)
        return true
    }
    /// Makes each kind and reads it back, without asking for anything.
    static var isReadBack: Bool {
        (0..<50).allSatisfy { n in
            guard let a = moving(4000 + n, "no display", 3), let b = joining(5000 + n, 6000 + n, 1), let c = removing(7000 + n) else { return false }
            return c.value(forKey: "spaceID") as? Int == 7000 + n && a.value(forKey: "spaceID") as? Int == 4000 + n && a.value(forKey: "displayIdentifier") as? String == "no display" && a.value(forKey: "index") as? Int == 3
                && b.value(forKey: "tileID") as? Int == 5000 + n && b.value(forKey: "parentID") as? Int == 6000 + n && b.value(forKey: "index") as? Int == 1
        }
    }
#endif
}

/// Takes a full-screen Space to another display in one step. Checked by what macOS shows afterwards; if that is not right, it goes back,
/// and this way is not tried again until the next start.
@MainActor final class SpaceCarrier {
    enum Outcome: Equatable { case done, refused }
    private static var wasRefused = false
    static var isOffered: Bool { SpaceOperations.canMove && !wasRefused }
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
