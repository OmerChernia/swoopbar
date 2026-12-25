/// Ids of tiles. Most are a bundle id. Two apps side by side in one full-screen Space share a tile, with an id made of both.
public enum TileID {
    private static let mark = "pair:"
    /// nil without apps. One app with two windows side by side is an ordinary tile. Which app is on the left does not matter.
    public static func of(_ apps: [String]) -> String? {
        let all = Set(apps)
        return all.count < 2 ? apps.first : mark + all.sorted().joined(separator: "|")
    }
    public static func apps(_ id: String) -> [String] { isPair(id) ? id.dropFirst(mark.count).split(separator: "|").map(String.init) : [id] }
    public static func isPair(_ id: String) -> Bool { id.hasPrefix(mark) }
}

/// A full-screen Space with its apps, as macOS lists them. Two in Split View.
public struct FullScreenPlace: Equatable {
    public struct App: Equatable {
        public let id: String
        public let window: SpaceWindow?
        public init(id: String, window: SpaceWindow?) { self.id = id; self.window = window }
    }
    public let space: Int
    public let apps: [App]
    public let tile: String

    /// nil for a desktop, or when no app is known.
    public init?(_ s: Space, bundleID: (Int32) -> String?) {
        guard s.kind == .fullScreen else { return nil }
        var found = s.windows.compactMap { w in bundleID(w.pid).map { App(id: $0, window: w) } }
        if found.isEmpty { found = s.pids.compactMap(bundleID).prefix(1).map { App(id: $0, window: nil) } }
        guard let tile = TileID.of(found.map(\.id)) else { return nil }
        space = s.id; apps = found; self.tile = tile
    }
    public func has(_ app: String) -> Bool { apps.contains { $0.id == app } }
    /// Each tile once, left to right.
    public static func tiles(_ all: [FullScreenPlace]) -> [String] {
        var seen = Set<String>()
        return all.map(\.tile).filter { seen.insert($0).inserted }
    }
}

/// Which of the two apps of a shared Space had the keyboard last.
public struct SplitFocus {
    private var last: [Int: String] = [:]
    public init() {}
    /// `shown` are the places that can be seen now; `all` also the others, so that Spaces that are gone are forgotten.
    public mutating func note(_ app: String, shown: Set<Int>, all: [FullScreenPlace]) {
        last = last.filter { old in all.contains { $0.space == old.key } }
        for p in all where shown.contains(p.space) && p.apps.count > 1 && p.has(app) { last[p.space] = app }
    }
    /// The app that gets the keyboard after a jump there.
    public func app(in p: FullScreenPlace) -> FullScreenPlace.App? { p.apps.first { $0.id == last[p.space] } ?? p.apps.first }
    /// Without the control permission macOS picks the Space by the app, so an app that is full screen only here is the better one.
    public func appToActivate(in p: FullScreenPlace, all: [FullScreenPlace]) -> FullScreenPlace.App? {
        func isOnlyHere(_ a: FullScreenPlace.App) -> Bool { !all.contains { $0.space != p.space && $0.has(a.id) } }
        guard let wanted = app(in: p) else { return nil }
        return isOnlyHere(wanted) ? wanted : p.apps.first(where: isOnlyHere) ?? wanted
    }
}

/// The small icons on the desktop tile: a few, then a count.
public enum DesktopIcons {
    public static let limit = 4
    /// Apps with a visible window, front to back, each once.
    public static func apps(_ windows: [DesktopWindow]) -> [String] {
        var seen = Set<String>()
        return windows.filter { $0.isVisible && seen.insert($0.bundleID).inserted }.map(\.bundleID)
    }
    public static func choose(_ apps: [String]) -> (shown: [String], more: Int) {
        apps.count <= limit ? (apps, 0) : (Array(apps.prefix(limit - 1)), apps.count - limit + 1)
    }
}
