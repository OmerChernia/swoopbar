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
        /// Bundle ids of full-screen apps, left to right.
        let fullScreenApps: [String]
        let currentApp: String?
        var display: String { here?.display ?? "" }
        var current: Space? { here?.currentSpace }
        /// Ids of the Spaces, left to right.
        var order: [Int] { here?.spaces.map(\.id) ?? [] }
        var desktopIDs: Set<Int> { Self.desktops(here.map { [$0] } ?? []) }
        var desktopsAnywhere: Set<Int> { Self.desktops(all) }
        /// The Spaces that can be seen now, on every display.
        var shown: Set<Int> { DisplaySpaces.shown(all) }
        var others: [DisplaySpaces] { all.filter { $0.display != display } }

        /// Full-screen windows of an app with the Space of each.
        func fullScreenWindows(of id: String) -> [(space: Int, window: SpaceWindow)] { Self.windows(of: id, here?.spaces ?? []) }
        func fullScreenWindowsAnywhere(of id: String) -> [(space: Int, window: SpaceWindow)] { Self.windows(of: id, all.flatMap(\.spaces)) }
        private static func windows(of id: String, _ spaces: [Space]) -> [(space: Int, window: SpaceWindow)] {
            spaces.filter { $0.kind == .fullScreen }.flatMap { s in
                s.windows.filter { NSRunningApplication(processIdentifier: $0.pid)?.bundleIdentifier == id }.map { (s.id, $0) }
            }
        }
        private static func desktops(_ d: [DisplaySpaces]) -> Set<Int> { Set(d.flatMap(\.spaces).filter { $0.kind == .desktop }.map(\.id)) }
    }

    func snapshot(screen: NSScreen?) -> Snapshot { snapshot(display: screen?.uuid) }
    func snapshot(display: String?) -> Snapshot {
        guard let raw = displays?(connection)?.takeRetainedValue() as? [[String: Any]] else { return Snapshot(all: [], here: nil, fullScreenApps: [], currentApp: nil) }
        let all = DisplaySpaces.parse(raw), here = DisplaySpaces.of(display, in: all)
        func app(_ pid: Int32) -> String? { NSRunningApplication(processIdentifier: pid)?.bundleIdentifier }
        var seen = Set<String>()
        let apps = (here?.spaces ?? []).filter { $0.kind == .fullScreen }.flatMap(\.pids).compactMap(app).filter { seen.insert($0).inserted }
        let current = here?.currentSpace
        return Snapshot(all: all, here: here, fullScreenApps: apps,
                        currentApp: current?.kind == .fullScreen ? current?.pids.compactMap(app).first : nil)
    }

    func space(ofWindow id: Int) -> Int? {
        (windowSpaces?(connection, 7, [id] as CFArray)?.takeRetainedValue() as? [Int])?.first
    }

    /// Regular windows that belong to a desktop Space of the display, front to back. Reads no titles.
    func desktopWindows(_ snapshot: Snapshot) -> [DesktopWindow] {
        guard let list = CGWindowListCopyWindowInfo([.excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        let desktops = snapshot.desktopIDs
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
    var uuid: String? {
        guard let n = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let u = CGDisplayCreateUUIDFromDisplayID(n)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, u) as String
    }
}
