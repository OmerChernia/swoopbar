import AppKit
import SwoopbarCore
import SwoopbarUI

/// Starts everything and connects the parts.
final class AppDelegate: NSObject, NSApplicationDelegate, UsesServices {
    let services = Services()
    private let thumb = ThumbButtonSource()
    private let trackpad = TrackpadSource()
    private lazy var overview = OverviewController(services)
    private var arrangement = NSScreen.arrangement
    private lazy var hold = HoldController(services, overview: overview)
    private lazy var menu = StatusMenu()
    private lazy var settings = SettingsController(services, thumb: thumb, trackpad: trackpad)
    private lazy var welcome = WelcomeController(services, thumb: thumb, trackpad: trackpad)

    func applicationDidFinishLaunching(_ n: Notification) {
        let isNew = !preferences.wasWelcomed
        menu.onOverview = { [weak self] in self?.overview.open("menu") }
        menu.onSettings = { [weak self] in self?.settings.open() }
        menu.onWelcome = { [weak self] in self?.welcome.open() }
        menu.needsPermission = { [weak self] in self?.services.instantNeedsPermission ?? false }
        menu.onPermission = { WindowRaiser.askPermission() }
        jumper.wantsInstant = { [weak self] in self?.preferences.instantJump ?? false }
        log.write("started, instant=\(preferences.instantJump) allowed=\(InstantSpaces.isAllowed)")
        thumb.onState = { [weak self] in self?.showState(); self?.log.write("mouse \($0)") }
        thumb.onNote = { [weak self] in self?.log.write("mouse: \($0)") }
        for source in [thumb, trackpad] as [InputSource] {
            source.onEvent = { [weak self, weak source] in if let source { self?.hold.handle($0, from: source) } }
        }
        // Each input starts only once it was chosen: the mouse makes macOS ask about Bluetooth.
        if preferences.usesTrackpad { trackpad.start() }
        if preferences.usesMouse { thumb.start() }
        settings.onInputs = { [weak self] in self?.showState() }
        welcome.onInputs = { [weak self] in self?.showState() }
        showState()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(spaceChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(appChanged), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(displaysChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        pictures.log = { [weak self] in self?.log.write($0) }
        pictures.isOn = preferences.showsPictures
        pictures.onChange = { [weak self] id in
            guard let self else { return }
            let p = self.pictures.picture(id)
            self.overview.showPicture(p, of: id)
            self.hold.showPicture(p, of: id)
        }
        spaceChanged()
        for t in services.currentTiles(screen: .underCursor).tiles { TileID.apps(t.id).forEach { _ = catalog.icon($0) } }       // so that the first strip opens at once
        if isNew { welcome.open() }
    }
    func applicationWillTerminate(_ n: Notification) { thumb.stop(); trackpad.stop(); PanelSpace.shared?.close() }
    private func showState() { menu.update(mouse: preferences.usesMouse ? thumb.state : nil, trackpad: preferences.usesTrackpad) }

    /// Also sent when only the Dock or a resolution detail changes; that must not close anything.
    @objc private func displaysChanged() {
        let now = NSScreen.arrangement
        guard now != arrangement else { return }
        arrangement = now
        log.write("displays changed, now \(now.count)")
        jumper.instant.note(displaysChanged: true)
        hold.displaysChanged()
        overview.displaysChanged()
    }
    @objc private func appChanged() { jumper.noteFocus() }
    @objc private func spaceChanged() {
        jumper.spaceChanged()
        jumper.instant.note()
        if !overview.overview.isOpen, !maker.isRunning { services.noteSpaces() }
        let id = spaces.snapshot(screen: .underCursor).current?.id ?? 0
        pictureOfThisSpace()
        log.write("space \(id), front=\(AppJumper.frontApp)\(overview.overview.isOpen ? ", overview open" : "")\(hold.stripShown ? ", strip open" : "")")
        hold.spaceChanged()
        overview.spaceChanged()
    }
    /// A moment after arriving, when the window has been drawn.
    private func pictureOfThisSpace() {
        guard pictures.isOn else { return }
        let id = spaces.snapshot(screen: .underCursor).current?.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let self, !self.hold.isHolding, !self.maker.isRunning, !self.overview.isMerging else { return }
            let s = self.spaces.snapshot(screen: .underCursor)
            guard s.current?.id == id else { return }
            if s.current?.kind == .desktop {
                self.pictures.refreshDesktop(.underCursor, s.display) { [weak self] in self?.spaces.snapshot(screen: .underCursor).current?.id == id }
            } else { self.services.refreshPictures(s, first: s.currentTile) }
        }
    }
}
