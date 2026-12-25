import AppKit
import SwoopbarCore
import SwoopbarUI

/// What the controllers share: settings, the readers of the system, and the ways to move.
final class Services {
    let preferences = Preferences(store: UserDefaults.standard)
    let catalog = AppCatalog()
    let spaces = SpaceReader()
    let log = DiagnosticLog()
    let pictures = WindowPictures()
    private(set) lazy var jumper = AppJumper(spaces: spaces, log: log)
    private(set) lazy var maker = FullScreenMaker(spaces: spaces, instant: jumper.instant, wantsInstant: { [weak self] in self?.preferences.instantJump ?? false })
    lazy var orders = DisplayOrders(saved: preferences.displayOrders, seed: preferences.order)

    var instantNeedsPermission: Bool { InstantSpaces.isSupported && preferences.instantJump && !InstantSpaces.isAllowed }

    /// The tiles of one display. Dock swipes stay on a display, so its list does too.
    func currentTiles(screen: NSScreen?) -> (tiles: [Tile], start: Int, snapshot: SpaceReader.Snapshot) { currentTiles(display: screen?.uuid) }
    func currentTiles(display: String?) -> (tiles: [Tile], start: Int, snapshot: SpaceReader.Snapshot) {
        let s = spaces.snapshot(display: display)
        var apps = s.fullScreenApps
        if s.all.isEmpty {        // Spaces cannot be read: the usual apps that are running
            let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
            apps = orders.order(s.display).saved.filter(running.contains)
        }
        if orders.learn(apps, on: s.display) { preferences.displayOrders = orders.saved }
        let tiles = orders.order(s.display).tiles(fullScreen: apps)
        let start = StartTile.index(tiles: tiles, currentKind: s.current?.kind, currentApp: s.currentApp,
                                    frontmost: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        return (tiles, start, s)
    }
    func reorder(_ visible: [String], on display: String) {
        orders.reorder(visible: visible, on: display)
        preferences.displayOrders = orders.saved
    }
    func models(_ tiles: [Tile], on display: String) -> [TileModel] {
        tiles.map { TileModel(id: $0.id, name: catalog.name($0.id), icon: catalog.icon($0.id),
                              tint: preferences.color(for: $0.id)?.rgb ?? catalog.automaticColor($0.id),
                              picture: pictures.picture(PictureKey(display: display, app: $0.id))) }
    }
    var tintOpacity: Double { TintStrength.opacity(preferences.tintStrength) }

    /// One window for each full-screen app of each display.
    func refreshPictures(_ s: SpaceReader.Snapshot, only app: String? = nil) {
        guard pictures.isOn else { return }
        var seen = Set<PictureKey>()
        let all = s.all.flatMap { d in
            d.spaces.filter { $0.kind == .fullScreen }.flatMap(\.windows).compactMap { w in
                NSRunningApplication(processIdentifier: w.pid)?.bundleIdentifier.map { (id: PictureKey(display: d.display, app: $0), window: w.id) }
            }
        }.filter { seen.insert($0.id).inserted }
        let first = app.map { PictureKey(display: s.display, app: $0) }
        pictures.refresh(all.filter { $0.id == first } + all.filter { $0.id != first }, displays: s.all.map(\.display))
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
