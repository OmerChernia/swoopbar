import AppKit
import SwoopbarCore

/// Read-only access to Spaces through SkyLight, loaded at run time.
/// If anything is missing, everything returns empty and the strip shows the fixed apps.
final class SpaceReader {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Displays = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias WindowSpaces = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    private var connection: Int32 = 0
    private var displays: Displays?
    private var windowSpaces: WindowSpaces?
    private var library: UnsafeMutableRawPointer?

    init() {
        guard let lib = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let c = dlsym(lib, "SLSMainConnectionID"), let d = dlsym(lib, "SLSCopyManagedDisplaySpaces") else { return }
        library = lib
        connection = unsafeBitCast(c, to: Connection.self)()
        displays = unsafeBitCast(d, to: Displays.self)
        windowSpaces = dlsym(lib, "SLSCopySpacesForWindows").map { unsafeBitCast($0, to: WindowSpaces.self) }
    }

    /// Everything is about one display, except what says otherwise.
    struct Snapshot {
        let all: [DisplaySpaces]
        let here: DisplaySpaces?
        /// Full-screen Spaces with their apps, left to right: on this display, and on every display.
        let places: [FullScreenPlace]
        let placesAnywhere: [FullScreenPlace]
        /// The tiles of the full-screen Spaces, each once.
        var fullScreenTiles: [String] { FullScreenPlace.tiles(places) }
        /// Bundle ids of the full-screen apps, those of a pair too.
        var fullScreenApps: Set<String> { Set(places.flatMap(\.apps).map(\.id)) }
        /// nil while a desktop shows.
        var currentTile: String? { places.first { $0.space == current?.id }?.tile }
        func places(ofTile id: String) -> [FullScreenPlace] { places.filter { $0.tile == id } }
        var display: String { here?.display ?? "" }
        var current: Space? { here?.currentSpace }
        /// Ids of the Spaces, left to right.
        var order: [Int] { here?.spaces.map(\.id) ?? [] }
        var desktopIDs: Set<Int> { Self.desktops(here.map { [$0] } ?? []) }
        var desktopsAnywhere: Set<Int> { Self.desktops(all) }
        /// The Spaces that can be seen now, on every display.
        var shown: Set<Int> { DisplaySpaces.shown(all) }
        var others: [DisplaySpaces] { all.filter { $0.display != display } }

        /// Full-screen windows of an app with the Space of each, those in a pair too.
        func fullScreenWindowsAnywhere(of app: String) -> [(space: Int, window: SpaceWindow)] {
            placesAnywhere.flatMap { p in p.apps.filter { $0.id == app }.compactMap { a in a.window.map { (p.space, $0) } } }
        }
        private static func desktops(_ d: [DisplaySpaces]) -> Set<Int> { Set(d.flatMap(\.spaces).filter { $0.kind == .desktop }.map(\.id)) }
    }

    func snapshot(screen: NSScreen?) -> Snapshot { snapshot(display: screen?.uuid) }
    func snapshot(display: String?) -> Snapshot {
        guard let raw = displays?(connection)?.takeRetainedValue() as? [[String: Any]] else { return Snapshot(all: [], here: nil, places: [], placesAnywhere: []) }
        let all = DisplaySpaces.parse(raw), here = DisplaySpaces.of(display, in: all)
        func places(_ s: [Space]) -> [FullScreenPlace] { s.compactMap { FullScreenPlace($0) { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier } } }
        return Snapshot(all: all, here: here, places: places(here?.spaces ?? []), placesAnywhere: places(all.flatMap(\.spaces)))
    }

#if DEBUG
    /// The tile of each full-screen window, with its Space.
    func tiles() -> [(space: Int, tile: Int, window: Int)] {
        (displays?(connection)?.takeRetainedValue() as? [[String: Any]] ?? []).flatMap { $0["Spaces"] as? [[String: Any]] ?? [] }.flatMap { s in
            ((s["TileLayoutManager"] as? [String: Any])?["TileSpaces"] as? [[String: Any]] ?? []).compactMap { t in
                guard let a = s["id64"] as? Int, let b = t["id64"] as? Int, let w = t["TileWindowID"] as? Int else { return nil }
                return (a, b, w)
            }
        }
    }
#endif
    func space(ofWindow id: Int) -> Int? {
        (windowSpaces?(connection, 7, [id] as CFArray)?.takeRetainedValue() as? [Int])?.first
    }

    /// Regular windows that belong to a desktop Space of the display, front to back. Reads no titles.
    /// `only` asks about one of its desktops.
    func desktopWindows(_ snapshot: Snapshot, only: Int? = nil) -> [DesktopWindow] {
        guard let list = CGWindowListCopyWindowInfo([.excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        let desktops = only.map { [$0] } ?? snapshot.desktopIDs
        guard !desktops.isEmpty else { return [] }
        let flags = windowFlags(spaces: desktops)
        var apps: [Int32: NSRunningApplication?] = [:]
        return list.compactMap { w in
            guard (w[kCGWindowLayer as String] as? Int) == 0, (w[kCGWindowAlpha as String] as? Double ?? 0) > 0,
                  let id = w[kCGWindowNumber as String] as? Int, let pid = w[kCGWindowOwnerPID as String] as? Int32, pid != getpid(),
                  let b = w[kCGWindowBounds as String] as? [String: Double], b["Width"] ?? 0 >= 160, b["Height"] ?? 0 >= 100 else { return nil }
            if apps[pid] == nil { apps[pid] = .some(NSRunningApplication(processIdentifier: pid)) }
            guard let app = apps[pid] ?? nil, app.activationPolicy == .regular, let bundle = app.bundleIdentifier else { return nil }
            let visible: Bool
            if let flags {
                guard let f = flags[id], let p = WindowPresence(tags: f.tags, attributes: f.attributes, appIsHidden: app.isHidden) else { return nil }
                visible = p == .visible
            } else {
                guard let on = windowSpaces?(connection, 7, [id] as CFArray)?.takeRetainedValue() as? [Int], !desktops.isDisjoint(with: on) else { return nil }
                visible = true
            }
            return DesktopWindow(id: id, pid: pid, bundleID: bundle, isVisible: visible)
        }
    }

    private typealias CopyWindows = @convention(c) (Int32, UInt32, CFArray, UInt32, UnsafeMutablePointer<UInt64>, UnsafeMutablePointer<UInt64>) -> Unmanaged<CFArray>?
    private typealias Query = @convention(c) (Int32, CFArray, Int32) -> Unmanaged<CFTypeRef>?
    private typealias Result = @convention(c) (CFTypeRef) -> Unmanaged<CFTypeRef>?
    private typealias Advance = @convention(c) (CFTypeRef) -> Bool
    private typealias Get32 = @convention(c) (CFTypeRef) -> UInt32
    private typealias Get64 = @convention(c) (CFTypeRef) -> UInt64

    /// Flags of all windows of these Spaces, minimised ones included; nil if macOS does not offer them.
    private func windowFlags(spaces: Set<Int>) -> [Int: (tags: UInt64, attributes: UInt64)]? {
        func load<T>(_ name: String, _ type: T.Type) -> T? { dlsym(library, name).map { unsafeBitCast($0, to: type) } }
        guard library != nil, let copy = load("SLSCopyWindowsWithOptionsAndTags", CopyWindows.self), let query = load("SLSWindowQueryWindows", Query.self),
              let result = load("SLSWindowQueryResultCopyWindows", Result.self), let advance = load("SLSWindowIteratorAdvance", Advance.self),
              let number = load("SLSWindowIteratorGetWindowID", Get32.self), let tags = load("SLSWindowIteratorGetTags", Get64.self),
              let attributes = load("SLSWindowIteratorGetAttributes", Get64.self) else { return nil }
        var set: UInt64 = 0, clear: UInt64 = 0
        guard let windows = copy(connection, 0, Array(spaces) as CFArray, 7, &set, &clear)?.takeRetainedValue() else { return nil }
        let count = CFArrayGetCount(windows)
        guard count > 0 else { return [:] }
        guard let q = query(connection, windows, Int32(count))?.takeRetainedValue(), let it = result(q)?.takeRetainedValue() else { return nil }
        var out: [Int: (tags: UInt64, attributes: UInt64)] = [:]
        while advance(it) { out[Int(number(it))] = (tags(it), attributes(it)) }
        return out
    }
}

extension NSScreen {
    static var underCursor: NSScreen? {
        let p = NSEvent.mouseLocation
        return screens.first { NSMouseInRect(p, $0.frame, false) } ?? main
    }
    static func with(uuid: String) -> NSScreen? { screens.first { $0.uuid == uuid } }
    /// Which displays there are, and where. Changes when one comes, goes or moves, but not when the Dock hides.
    static var arrangement: [String] { screens.map { "\($0.uuid ?? "") \($0.frame)" }.sorted() }
    /// Puts the pointer in the middle. Dock swipes move the display that has it.
    func takePointer() {
        guard let n = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return }
        let b = CGDisplayBounds(n)
        CGWarpMouseCursorPosition(CGPoint(x: b.midX, y: b.midY))
        CGAssociateMouseAndMouseCursorPosition(1)        // or macOS holds the pointer still for a moment
    }
    /// Dock swipes move the display that has the pointer. Lends it to another one; the result puts it back. nil if it is there already.
    static func lendPointer(to display: String?) -> (() -> Void)? {
        guard let display, let screen = with(uuid: display), underCursor?.uuid != display, let place = CGEvent(source: nil)?.location else { return nil }
        screen.takePointer()
        return {
            guard underCursor?.uuid == display else { return }       // moved on by hand
            CGWarpMouseCursorPosition(place)
            CGAssociateMouseAndMouseCursorPosition(1)
        }
    }
    var uuid: String? {
        guard let n = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let u = CGDisplayCreateUUIDFromDisplayID(n)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, u) as String
    }
}
