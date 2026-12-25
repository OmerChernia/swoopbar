import Foundation

public struct SpaceWindow: Equatable {
    public let id: Int
    public let pid: Int32
    public init(id: Int, pid: Int32) { self.id = id; self.pid = pid }
}

public struct Space: Equatable {
    public enum Kind: Equatable { case desktop, fullScreen, other }
    public let id: Int
    public let kind: Kind
    public let pids: [Int32]
    /// The full-screen window of each app on this Space (two in Split View).
    public let windows: [SpaceWindow]
    public init(id: Int, kind: Kind, pids: [Int32], windows: [SpaceWindow] = []) {
        self.id = id; self.kind = kind; self.pids = pids; self.windows = windows
    }
}

/// What a window on a desktop Space looks like now, from the window server's flags.
/// The flag values were observed on macOS 27.2 and are not documented.
public enum WindowPresence: Equatable {
    case visible, minimized, hidden
    /// nil for windows that an app closed but still keeps.
    public init?(tags: UInt64, attributes: UInt64, appIsHidden: Bool) {
        guard tags & 0x1 != 0 || (tags & 0x2 != 0 && tags & 0x8000_0000 != 0) else { return nil }
        if attributes & 0x2 != 0 { self = .visible }
        else if tags & 0x1000_0000_0000_0000 != 0 { self = .minimized }
        else if appIsHidden { self = .hidden }
        else { return nil }
    }
}

public struct DisplaySpaces: Equatable {
    public let display: String
    public let current: Int?
    public let spaces: [Space]

    public var currentSpace: Space? { spaces.first { $0.id == current } }
    /// The Spaces of one display. When all displays share their Spaces, macOS lists them once under a name of its own, and that entry serves for every display.
    public static func of(_ display: String?, in all: [DisplaySpaces]) -> DisplaySpaces? { all.first { $0.display == display } ?? all.first }
    /// The Spaces that can be seen now, one for each display.
    public static func shown(_ all: [DisplaySpaces]) -> Set<Int> { Set(all.compactMap(\.current)) }

    /// Reads the dictionaries that SkyLight returns. Anything unexpected is skipped.
    public static func parse(_ raw: [[String: Any]]) -> [DisplaySpaces] {
        raw.map { d in
            let spaces = (d["Spaces"] as? [[String: Any]] ?? []).compactMap { s -> Space? in
                guard let id = int(s["id64"]) ?? int(s["ManagedSpaceID"]) else { return nil }
                let kind: Space.Kind = switch int(s["type"]) { case 0: .desktop; case 4: .fullScreen; default: .other }
                var pids = ints(s["pid"])
                let tiles = (s["TileLayoutManager"] as? [String: Any])?["TileSpaces"] as? [[String: Any]] ?? []
                pids += tiles.flatMap { ints($0["pid"]) }
                var windows = tiles.compactMap { t -> SpaceWindow? in
                    guard let w = int(t["TileWindowID"]) ?? int(t["fs_wid"]), let pid = ints(t["pid"]).first else { return nil }
                    return SpaceWindow(id: w, pid: Int32(truncatingIfNeeded: pid))
                }
                if windows.isEmpty, let w = int(s["fs_wid"]), let pid = pids.first {
                    windows = [SpaceWindow(id: w, pid: Int32(truncatingIfNeeded: pid))]
                }
                var seen = Set<Int>()
                return Space(id: id, kind: kind, pids: pids.filter { $0 > 0 && seen.insert($0).inserted }.map(Int32.init(truncatingIfNeeded:)), windows: windows)
            }
            return DisplaySpaces(display: d["Display Identifier"] as? String ?? "",
                                 current: int((d["Current Space"] as? [String: Any])?["id64"]), spaces: spaces)
        }
    }
    private static func int(_ v: Any?) -> Int? { (v as? NSNumber)?.intValue }
    private static func ints(_ v: Any?) -> [Int] {
        if let n = int(v) { return [n] }
        return (v as? [Any])?.compactMap(int) ?? []
    }
}

public enum StartTile {
    /// The tile of what is on the screen now: the full-screen app or pair, else the desktop.
    public static func index(tiles: [Tile], currentKind: Space.Kind?, currentTile: String?, frontmost: String?) -> Int {
        func at(_ id: String?) -> Int? { id.flatMap { id in tiles.firstIndex { $0.id == id } } }
        let desktop = at(AppID.desktop) ?? 0
        switch currentKind {
        case .fullScreen: return at(currentTile) ?? at(frontmost) ?? desktop
        case .desktop: return desktop
        default: return at(frontmost) ?? desktop
        }
    }
}

/// A regular window on a desktop Space. Holds no title.
public struct DesktopWindow: Equatable {
    public let id: Int
    public let pid: Int32
    public let bundleID: String
    public let isVisible: Bool       // false when minimised, or when its app is hidden
    public init(id: Int, pid: Int32, bundleID: String, isVisible: Bool = true) {
        self.id = id; self.pid = pid; self.bundleID = bundleID; self.isVisible = isVisible
    }
}

public struct WindowGroup: Identifiable, Equatable {
    public let id: String        // bundle id
    public let pid: Int32
    public let count: Int
    public let visibleCount: Int
    public init(id: String, pid: Int32, count: Int, visibleCount: Int) {
        self.id = id; self.pid = pid; self.count = count; self.visibleCount = visibleCount
    }

    /// Grouped by app, front to back order kept, apps with nothing visible last.
    public static func group(_ windows: [DesktopWindow]) -> [WindowGroup] {
        var order: [String] = [], counts: [String: Int] = [:], visible: [String: Int] = [:], pids: [String: Int32] = [:]
        for w in windows {
            if counts[w.bundleID] == nil { order.append(w.bundleID); pids[w.bundleID] = w.pid }
            counts[w.bundleID, default: 0] += 1
            if w.isVisible { visible[w.bundleID, default: 0] += 1 }
        }
        let groups = order.map { WindowGroup(id: $0, pid: pids[$0]!, count: counts[$0]!, visibleCount: visible[$0] ?? 0) }
        return groups.filter { $0.visibleCount > 0 } + groups.filter { $0.visibleCount == 0 }
    }
}
