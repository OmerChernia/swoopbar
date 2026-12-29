import AppKit
import SwoopbarCore
import SwoopbarUI

/// What the controllers share: settings, the readers of the system, and the ways to move.
final class Services {
    let preferences: Preferences
    let catalog = AppCatalog()
    let spaces = SpaceReader()
    let log: DiagnosticLog
    let pictures = WindowPictures()
    private(set) lazy var jumper = AppJumper(spaces: spaces, log: log)
    private(set) lazy var maker = FullScreenMaker(spaces: spaces, instant: jumper.instant, wantsInstant: { [weak self] in self?.preferences.instantJump ?? false })
    lazy var orders = DisplayOrders(saved: preferences.displayOrders, seed: preferences.order)

    init(store: KeyValueStore = UserDefaults.standard, log: DiagnosticLog = DiagnosticLog()) { preferences = Preferences(store: store); self.log = log }

    private(set) var history = SpaceHistory()
    /// Not while the app itself moves the screen; only where that ends counts.
    func noteSpaces() { history.note(spaces.snapshot(display: nil).all, at: ProcessInfo.processInfo.systemUptime) }
    /// Where a display goes when a Space leaves it. nil if it does not show that one.
    func goal(leaving space: Int, on display: String) -> Int? { history.goal(leaving: space, on: display, in: spaces.snapshot(display: display).all) }

    var instantNeedsPermission: Bool { InstantSpaces.isSupported && preferences.instantJump && !InstantSpaces.isAllowed }

    /// The tiles of one display. Dock swipes stay on a display, so its list does too.
    func currentTiles(screen: NSScreen?) -> (tiles: [Tile], start: Int, snapshot: SpaceReader.Snapshot) { currentTiles(display: screen?.uuid) }
    func currentTiles(display: String?) -> (tiles: [Tile], start: Int, snapshot: SpaceReader.Snapshot) {
        let s = spaces.snapshot(display: display)
        var apps = s.fullScreenTiles
        if s.all.isEmpty {        // Spaces cannot be read: the usual apps that are running
            let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
            apps = orders.order(s.display).saved.filter(running.contains)
        }
        if orders.learn(apps, on: s.display) { preferences.displayOrders = orders.saved }
        let tiles = orders.order(s.display).tiles(fullScreen: apps)
        let start = StartTile.index(tiles: tiles, currentKind: s.current?.kind, currentTile: s.currentTile,
                                    frontmost: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        return (tiles, start, s)
    }
    func reorder(_ visible: [String], on display: String) {
        orders.reorder(visible: visible, on: display)
        preferences.displayOrders = orders.saved
    }
    func placePair(_ pair: String, at target: String, on display: String) {
        orders.placePair(pair, at: target, on: display)
        preferences.displayOrders = orders.saved
    }
    /// `windows` are those of the desktops of `s`, if the caller has them already.
    func models(_ tiles: [Tile], in s: SpaceReader.Snapshot, windows: [DesktopWindow]? = nil) -> [TileModel] {
        tiles.map { t in
            guard TileID.isPair(t.id) else {
                let desk = t.id == AppID.desktop ? DesktopIcons.choose(desktopApps(s, windows)) : ([], 0)
                return TileModel(id: t.id, name: catalog.name(t.id), icon: catalog.icon(t.id), tint: tint(t.id),
                                 picture: pictures.picture(PictureKey(display: s.display, tile: t.id)), smallIcons: desk.0.map(catalog.icon), more: desk.1)
            }
            // As they are on the screen, from left to right.
            let apps = s.places(ofTile: t.id).first?.apps.map(\.id) ?? TileID.apps(t.id)
            return TileModel(pair: t.id, apps.map { TileModel.Part(id: $0, name: catalog.name($0), icon: catalog.icon($0), tint: tint($0, in: t.id),
                                                                   picture: pictures.picture(PictureKey(display: s.display, tile: t.id, app: $0))) })
        }
    }
    /// A pair has the colours of its two apps, unless it was given one of its own.
    private func tint(_ app: String, in tile: String? = nil) -> RGB {
        (tile.flatMap(preferences.color) ?? preferences.color(for: app))?.rgb ?? catalog.automaticColor(app)
    }
    func recolored(_ t: TileModel) -> TileModel {
        var t = t
        t.tint = t.parts.isEmpty ? tint(t.id) : t.tint
        for i in t.parts.indices { t.parts[i].tint = tint(t.parts[i].id, in: t.id) }
        return t
    }
    /// Apps with a window that can be seen on the desktop where the tile leads.
    private func desktopApps(_ s: SpaceReader.Snapshot, _ windows: [DesktopWindow]?) -> [String] {
        if let windows, s.desktopIDs.count == 1 { return DesktopIcons.apps(windows) }
        return jumper.desktop(of: s).map { DesktopIcons.apps(spaces.desktopWindows(s, only: $0)) } ?? []
    }
    var tintOpacity: Double { TintStrength.opacity(preferences.tintStrength) }

    /// One window for each full-screen app of each display; a pair has two. `first` is the tile to begin with.
    func refreshPictures(_ s: SpaceReader.Snapshot, first tile: String? = nil) {
        guard pictures.isOn else { return }
        var seen = Set<PictureKey>()
        let all = s.all.flatMap { d in
            s.placesAnywhere.filter { p in d.spaces.contains { $0.id == p.space } }.flatMap { p in
                p.apps.compactMap { a in a.window.map { (id: PictureKey(display: d.display, tile: p.tile, app: TileID.isPair(p.tile) ? a.id : nil), window: $0.id) } }
            }
        }.filter { seen.insert($0.id).inserted }
        func isFirst(_ k: PictureKey) -> Bool { k.display == s.display && k.tile == tile }
        pictures.refresh(all.filter { isFirst($0.id) } + all.filter { !isFirst($0.id) }, displays: s.all.map(\.display))
    }

    func showPictures(_ on: Bool) {
        preferences.showsPictures = on
        pictures.isOn = on
        if on { refreshPictures(spaces.snapshot(screen: .underCursor)) }
    }

    /// Jumps first and takes the panel away once the new Space is there, so that it covers the change. At most 0.3 s.
    func cover(with host: PanelHost, hide: @escaping () -> Void, _ jump: (@escaping () -> Void) -> Void) {
        let turn = host.turn
        let once = { if host.isOpen, host.turn == turn { hide() } }       // never a panel that was shown again meanwhile
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: once)
        pictures.pause()
        host.isCovering = true
        host.watch("a jump", limit: 0.3)
        jump(once)
    }
}

/// Short names for the shared parts, for classes that hold them.
protocol UsesServices { var services: Services { get } }
extension UsesServices {
    var preferences: Preferences { services.preferences }
    var catalog: AppCatalog { services.catalog }
    var spaces: SpaceReader { services.spaces }
    var log: DiagnosticLog { services.log }
    var pictures: WindowPictures { services.pictures }
    var jumper: AppJumper { services.jumper }
    var maker: FullScreenMaker { services.maker }
    var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
}
