import AppKit
import SwiftUI
import SwoopbarCore
import SwoopbarUI

/// The overview of one display.
final class Board {
    let panel = OverviewPanel()
    let display: String                                  // "" when Spaces cannot be read
    var frame = NSRect.zero
    var trip = OverviewTrip()
    var groupPIDs: [String: pid_t] = [:]
    var frontWindows: [String: Int] = [:]                // frontmost regular window of each app
    init(_ display: String) { self.display = display }
}

/// The overview, one on each display: what it lists, where a click goes, and full screen, close and minimise.
final class OverviewController: UsesServices {
    let services: Services
    /// Those that are open. Everything that takes time works on one of them, the active one; it has the keyboard.
    private var boards: [Board] = []
    private var active: Board!
    private var made: [String: Board] = [:]              // to use again
    private let link = OverviewLink()
    private var displaysDiffer = false                   // a display came or went while something was going on
    var overview: OverviewPanel { active.panel }
    private var display: String { active.display }
    private let raiser = WindowRaiser()
    private var groupPIDs: [String: pid_t] { active.groupPIDs }
    private var frontWindows: [String: Int] { active.frontWindows }
    private var overviewTimer: Timer?
    /// Two screens are being joined, or one split. Nothing may open or close the overview until it is over.
    private(set) var isMerging = false
    private var joiner: SpacesJoiner?
    private(set) var isLeaving = false      // a choice was made; the panel stays only until the new Space is there
    private var trip: OverviewTrip { get { active.trip } set { active.trip = newValue } }
    private var tripApp: NSRunningApplication?        // had the keyboard when the overview opened
    /// Open, and nothing chosen yet.
    var isUp: Bool { overview.isOpen && !isLeaving }

    init(_ services: Services) {
        self.services = services
        active = board(spaces.snapshot(screen: .underCursor).display)       // made now, so that the first one opens at once
        link.onMove = { [weak self] item, from, to, place in
            guard let self else { return false }
            let isMoving = self.move(item, from: from, to: to, place)
            if !isMoving { self.log.write("move \(item.id) \(from.prefix(4)) to \(to.prefix(4)) not started") }
            return isMoving
        }
        link.movesPairs = { SpaceCarrier.isOffered }
        link.joinable = { [weak self] item, from, to in
            guard let self, item.isTile, SpaceCarrier.isOffered, SpaceFuser.isOffered, self.maker.canGo, let b = self.boards.first(where: { $0.display == to }),
                  self.window(self.place(item.id, self.spaces.snapshot(display: from))) != nil else { return [] }
            return self.joinable(item.id, on: b)
        }
        link.onRefused = { [weak self] item, why in self?.log.write("move \(item.id) refused: \(why)") }
    }
    func spaceChanged() { for b in boards where !b.panel.model.isFrozen { b.panel.host.check("on a new Space") } }
    func displaysChanged() { displaysDiffer = overview.isOpen; if displaysDiffer { followDisplays() } }
    func showPicture(_ p: NSImage?, of id: PictureKey) {
        guard isUp, let m = boards.first(where: { $0.display == id.display })?.panel.model else { return }
        if let i = m.tiles.firstIndex(where: { $0.id == id.tile }) { m.tiles[i].setPicture(p, of: id.app) }
    }

    /// Something that takes time is going on; it belongs to the active overview.
    private var isBusy: Bool { isMerging || maker.isRunning || boards.contains { $0.panel.model.working != nil || $0.panel.model.isBusy } }
    /// The user does something in this overview. False if that has to wait for what goes on in another one.
    private func choose(_ b: Board, leaving: Bool = false) -> Bool {
        guard b.panel.isOpen, !isLeaving else { return false }
        if b === active { return true }
        guard !isMerging, leaving || !isBusy else { return false }
        active.panel.giveUpKeyboard()
        active.panel.model.expandedGroup = nil; active.panel.model.paletteTile = nil
        active = b
        b.panel.takeKeyboard()
        return true
    }
    private func board(_ display: String) -> Board {
        if let b = made[display] { return b }
        let b = Board(display)
        b.panel.host.log = { [log = services.log] in log.write(display.isEmpty ? $0 : "\($0) [\(display.prefix(4))]") }
        connect(b)
        made[display] = b
        return b
    }

    private func connect(_ b: Board) {
        let m = b.panel.model
        m.chosenColor = { [weak self] in self?.preferences.color(for: $0) }
        m.onClose = { [weak self] in self?.close($0) }
        m.onTile = { [weak self, weak b] id in
            guard let self, let b, self.choose(b, leaving: true) else { return }
            self.leave("tile \(id)") { self.jumper.jump(to: id, on: b.display, landed: $0) }
        }
        m.onReorder = { [weak self, weak b] ids in
            guard let self, let b, self.choose(b) else { return }
            self.services.reorder(ids, on: b.display)
            let selected = m.tiles.indices.contains(m.current) ? m.tiles[m.current].id : nil
            let byID = Dictionary(uniqueKeysWithValues: m.tiles.map { ($0.id, $0) })
            m.tiles = ids.compactMap { byID[$0] }
            m.current = m.tiles.firstIndex { $0.id == selected } ?? 0
        }
        m.onColor = { [weak self] id, color in
            guard let self else { return }
            self.preferences.setColor(color, for: id)
            for b in self.boards { b.panel.model.tiles = b.panel.model.tiles.map(self.services.recolored) }
        }
        m.onGroup = { [weak self, weak b] id in if let self, let b, self.choose(b) { self.selectGroup(id) } }
        m.onActivateGroup = { [weak self, weak b] id in
            guard let self, let b, self.choose(b, leaving: true) else { return }
            self.leave("app \(id)") { self.jumper.jump(to: id, on: b.display, onDesktop: true, landed: $0) }
        }
        m.onWindow = { [weak self, weak b] window in
            guard let self, let b, self.choose(b, leaving: true), let id = m.expandedGroup, let pid = b.groupPIDs[id] else { return }
            guard let element = self.raiser.element(window) else { return }
            self.leave("window of \(id)") { self.jumper.jump(to: id, on: b.display, onDesktop: true, raise: { [weak self] in self?.raiser.raise(element, pid: pid) }, landed: $0) }
        }
        m.onFullScreen = { [weak self, weak b] id, window, gap in if let self, let b, self.choose(b) { self.makeFullScreen(id, window: window, gap: gap) } else { m.carryBack() } }
        m.onLower = { [weak self, weak b] id in if let self, let b, self.choose(b) { self.act(.leaveFullScreen, on: .tile(id)) } }
        m.onAction = { [weak self, weak b] a, t in if let self, let b, self.choose(b) { self.act(a == .close ? .close : .minimize, on: t) } }
        m.joinable = { [weak self, weak b] id in if let self, let b, self.choose(b) { return self.joinable(id) }; return [] }
        m.onJoin = { [weak self, weak b] id, window, tile, side in if let self, let b, self.choose(b) { self.join(id, window: window, to: tile, side) } else { m.carryBack() } }
        m.onSplit = { [weak self, weak b] id in if let self, let b, self.choose(b) { self.splitPair(id) } }
        m.onAskPermission = { [weak self] in self?.close("permission"); WindowRaiser.askPermission() }
    }

    /// The displays to open on, the one with the pointer last. Only that one if all displays share their Spaces.
    private func wanted() -> [(display: String, screen: NSScreen, name: String?)] {
        guard let here = NSScreen.underCursor else { return [] }
        let s = spaces.snapshot(screen: here)
        let screens = NSScreen.screens.sorted { $0.frame.minX < $1.frame.minX }.filter { d in s.all.contains { $0.display == d.uuid } }
        guard screens.count > 1, screens.contains(here) else { return [(s.display, here, nil)] }
        let named = zip(screens, DisplayNames.unique(screens.map(\.localizedName))).map { (display: $0.uuid ?? "", screen: $0, name: Optional($1)) }
        return named.filter { $0.screen != here } + named.filter { $0.screen == here }
    }
    private func show(_ w: (display: String, screen: NSScreen, name: String?), _ reason: String, keyboard: Bool) -> Board {
        let b = board(w.display), m = b.panel.model
        b.frame = w.screen.frame
        b.trip.open(at: spaces.snapshot(display: w.display).current?.id)
        m.displayName = w.name
        m.offersJoining = canJoin
        m.tintOpacity = services.tintOpacity
        m.paletteTile = nil; m.expandedGroup = nil; m.windowList = .loading
        fill(b)
        b.panel.show(on: w.screen, reason: reason, takesKeyboard: keyboard)
        return b
    }
    private func connectDisplays() { link.members = boards.map { .init(model: $0.panel.model, id: $0.display, frame: $0.frame) } }

    func open(_ reason: String) {
        guard !isMerging else { return }
        let all = wanted()
        guard let here = all.last else { log.write("no screen for the overview"); return }
        if all.count > 1 { log.write("overview on \(all.count) displays, pointer on \(here.display.prefix(4))") }
        if !overview.isOpen { services.noteSpaces() }
        tripApp = NSWorkspace.shared.frontmostApplication
        isLeaving = false; displaysDiffer = false
        for b in boards where !all.contains(where: { $0.display == b.display }) { b.panel.hide("not here") }
        active = board(here.display)
        boards = all.map { show($0, reason, keyboard: $0.display == here.display) }
        connectDisplays()
        services.refreshPictures(spaces.snapshot(display: display))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            if InstantSpaces.missionControlIsOpen { self?.log.write("Mission Control opened together with the overview, front was \(self?.tripApp?.bundleIdentifier ?? "-")") }
        }
        overviewTimer?.invalidate()
        let timer = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in
            guard let self, self.overview.isOpen else { return }
            if self.displaysDiffer { self.followDisplays() }
            // Nothing may change under the hand, also not on the display where the drag goes.
            guard !self.boards.contains(where: { $0.panel.model.isFrozen }) else { return }
            self.boards.forEach(self.fill)
        }
        RunLoop.main.add(timer, forMode: .common)
        overviewTimer = timer
    }
    /// A display came, went or moved while the overview is open. Work that is going on ends first.
    private func followDisplays() {
        guard !isLeaving, !isBusy else { return }
        displaysDiffer = false
        link.members = []           // ends a drag between displays
        let all = wanted()
        guard let here = all.last else { close("displays changed"); return }
        let gone = boards.filter { b in !all.contains { $0.display == b.display } }
        gone.forEach { $0.panel.giveUpKeyboard(); $0.panel.hide("display gone"); _ = $0.trip.close(cancelled: false) }
        if gone.contains(where: { $0 === active }) { active = board(here.display) }
        boards = all.map { w in
            if let b = boards.first(where: { $0.display == w.display }), b.frame == w.screen.frame {
                if b.panel.model.displayName != w.name { b.panel.model.displayName = w.name }
                return b
            }
            return show(w, "displays changed", keyboard: w.display == display)
        }
        overview.takeKeyboard()
        connectDisplays()
        log.write("overview on \(boards.count) displays now")
        services.refreshPictures(spaces.snapshot(display: display))
    }
    /// What is open right now. Sets only what changed, so that nothing is drawn again for no reason.
    private func fill(_ b: Board) {
        let t = services.currentTiles(display: b.display), m = b.panel.model
        let windows = spaces.desktopWindows(t.snapshot), groups = WindowGroup.group(windows)
        b.groupPIDs = Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0.pid) })
        b.frontWindows = Dictionary(windows.filter(\.isVisible).map { ($0.bundleID, $0.id) } + windows.map { ($0.bundleID, $0.id) }) { first, _ in first }
        let tiles = services.models(t.tiles, in: t.snapshot, windows: windows)
        let boxes = boxes(groups)
        if m.tiles != tiles { m.tiles = tiles }
        if m.current != t.start { m.current = t.start }
        guard m.groups != boxes else { return }
        let count = m.groups.first { $0.id == m.expandedGroup }?.count
        m.groups = boxes
        guard let id = m.expandedGroup else { return }
        if let now = boxes.first(where: { $0.id == id }) {
            if now.count != count, case .items = m.windowList, b === active { loadWindows(of: id) }
        } else { m.expandedGroup = nil }
    }
    private func boxes(_ groups: [SwoopbarCore.WindowGroup]) -> [GroupModel] {
        groups.map { GroupModel(id: $0.id, name: catalog.name($0.id), icon: catalog.icon($0.id), count: $0.count, isDimmed: $0.visibleCount == 0) }
    }
    /// Closes the overviews, all or all but one.
    private func hide(_ reason: String, except: Board? = nil) {
        link.members = []
        for b in boards where b !== except { b.panel.giveUpKeyboard(); b.panel.hide(reason) }
        boards = boards.filter { $0 === except }
        // What shows once everything is over.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, !self.overview.isOpen, !self.maker.isRunning else { return }
            self.services.noteSpaces()
        }
    }
    /// For good: something was chosen or made.
    private func end(_ reason: String) {
        overviewTimer?.invalidate(); overviewTimer = nil
        raiser.forget()
        boards.forEach { _ = $0.trip.close(cancelled: false) }
        hide(reason)
    }
    func leave(_ reason: String, on display: String? = nil, _ jump: (@escaping () -> Void) -> Void) {
        guard !isLeaving, !isMerging else { return }
        if let display, let b = boards.first(where: { $0.display == display }) { _ = choose(b, leaving: true) }
        isLeaving = true
        overviewTimer?.invalidate(); overviewTimer = nil
        maker.cancel()
        raiser.forget()
        boards.forEach { _ = $0.trip.close(cancelled: false) }
        hide(reason, except: active)        // only this display changes
        services.cover(with: overview.host, hide: { [weak self] in self?.hide(reason); self?.isLeaving = false }, jump)
    }
    func close(_ reason: String) {
        if isMerging { log.write("stop asked: \(reason)"); joiner?.cancel(); maker.cancel(); return }
        isLeaving = false
        overviewTimer?.invalidate(); overviewTimer = nil
        maker.cancel()
        raiser.forget()
        // Without a choice, back to where the overview was opened.
        let cancelled = ["escape", "click outside", "thumb click"].contains(reason)
        let homes = boards.compactMap { b in b.trip.close(cancelled: cancelled).map { (b.display, $0) } }
        hide(reason)
        goHome(homes, tripApp)
    }
    /// One display after the other.
    private func goHome(_ homes: [(display: String, space: Int)], _ app: NSRunningApplication?) {
        guard let (display, home) = homes.first else { return }
        let giveBack = NSScreen.lendPointer(to: display)
        DispatchQueue.main.asyncAfter(deadline: .now() + (giveBack == nil ? 0 : 0.03)) { [weak self] in
            guard let self, !self.overview.isOpen else { giveBack?(); return }
            self.jumper.visit(home, on: display) { [weak self] arrived in
                giveBack?()
                if homes.count > 1 { self?.goHome(Array(homes.dropFirst()), app) } else if arrived { app?.activate(options: []) }
            }
        }
    }

    private func selectGroup(_ id: String) {
        let m = overview.model
        guard let g = m.groups.first(where: { $0.id == id }) else { return }
        if m.expandedGroup == id { m.expandedGroup = nil; return }
        if g.count == 1 { leave("app \(id)") { [jumper, display] in jumper.jump(to: id, on: display, onDesktop: true, landed: $0) }; return }      // needs no permission
        if !WindowRaiser.isTrusted {
            m.windowList = .needsPermission
            m.expandedGroup = id
            return
        }
        m.windowList = .loading
        m.expandedGroup = id
        loadWindows(of: id)
    }
    private func loadWindows(of id: String) {
        guard let pid = groupPIDs[id] else { return }
        let m = overview.model
        let current = spaces.snapshot(display: display).current?.id
        if let space = OverviewTrip.detour(current: current, windowSpace: frontWindows[id].flatMap(spaces.space(ofWindow:))), preferences.instantJump, InstantSpaces.isAllowed {
            m.isTravelling = true
            trip.travelled()
            jumper.visit(space, on: display) { [weak self] _ in
                guard let self, self.overview.isOpen else { return }
                self.readWindows(of: id, pid: pid)
                // macOS gives the keyboard to an app of the new Space; that must not close the overview.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                    guard let self, self.overview.isOpen else { return }
                    self.overview.takeKeyboard()
                    m.isTravelling = false
                }
            }
            return
        }
        readWindows(of: id, pid: pid)
    }
    private func readWindows(of id: String, pid: pid_t) {
        let m = overview.model
        let elsewhere = Set(boards.filter { $0 !== active }.flatMap { spaces.desktopWindows(spaces.snapshot(display: $0.display)) }.map(\.id))
        raiser.windows(pid: pid, except: elsewhere) { [weak self] items in
            guard let self, self.overview.isOpen, m.expandedGroup == id else { return }
            m.windowList = .items(items)
        }
    }

    /// Dropped from below on the top row. The order is saved only once the window really is full screen.
    private func makeFullScreen(_ id: String, window: Int?, gap: Int) {
        let m = overview.model
        guard WindowRaiser.isTrusted else {
            m.carryBack(.init("Opening a window in full screen needs \(Permission.control).", offersPermission: true))
            return
        }
        guard let pid = groupPIDs[id], !maker.isRunning, !isMerging else { m.carryBack(); return }
        let element = window.flatMap(raiser.element)
        if window != nil, element == nil { m.carryBack(); return }
        let target = FullScreenMaker.Target(pid: pid, window: window == nil ? frontWindows[id] : nil, element: element)
        let wanted = TileOrder.inserting(id, at: gap, into: m.tiles.map(\.id))
        jumper.cancelPending()
        trip.travelled()
        m.cover()
        Task { @MainActor in
            let began = now
            // Opaque first, so that the desktop does not flash behind it.
            await maker.pause(0.2)
            guard overview.isOpen else { return }
            let outcome = await maker.make(target, on: display)
            log.write("full screen \(id): \(outcome) ms=\(Int((now - began) * 1000))")
            if case .done(let space) = outcome {
                services.reorder(wanted, on: display)
                if maker.isCancelled { return }
                await maker.finish(on: space, pid: pid)
                if maker.isCancelled { return }
                // Opaque until macOS is done with its own animation, then straight to the app.
                await maker.pause(0.35)
                guard overview.isOpen, !maker.isCancelled else { return }
                end("full screen made")
                return
            }
            guard overview.isOpen, m.isBusy else { return }
            m.uncover()
            switch outcome {
            case .cannot: m.carryBack(.init("This window has no full screen."))
            case .failed: m.carryBack(.init("Full screen did not work. You can try again."))
            default: m.carryBack()
            }
            overview.takeKeyboard()
        }
    }

    // MARK: Two apps on one screen

    private var joinsFast: Bool { SpaceFuser.isOffered && maker.canGo }
    private var canJoin: Bool { WindowRaiser.isTrusted && joinsFast || SpacesJoiner.isOffered }
    private enum Joined { case yes(space: Int), cancelled, no(asBefore: Bool) }
    /// By a request, or else by the drag in Mission Control. Both windows are alone in full-screen Spaces of this display.
    @MainActor private func fuse(_ a: PairWindow, _ b: PairWindow, _ side: PairSide, name: String) async -> Joined {
        if joinsFast {
            let fuser = SpaceFuser(maker: maker, spaces: spaces), o = await fuser.join(a, to: b, side: side, on: display)
            log.write("join \(name), by request: \(o) ms=\(Int((now - began) * 1000))\(fuser.stages)")
            switch o {
            case .joined(let space): return .yes(space: space)
            case .refused: break
            case .stuck: return .no(asBefore: false)
            }
        }
        guard SpacesJoiner.isOffered, let work = SpacesJoiner(spaces: spaces, display: display) else { return .no(asBefore: true) }
        joiner = work
        boards.forEach { $0.panel.letThrough(true) }        // Mission Control opens on every display
        defer { boards.forEach { $0.panel.letThrough(false) }; joiner = nil }
        let o = await work.join(a, to: b, side: side)
        log.write("join \(name): \(o) ms=\(Int((now - began) * 1000))\(work.stages)")
        switch o {
        case .joined(let space):
            let fuser = SpaceFuser(maker: maker, spaces: spaces)
            await fuser.even(a, b, in: space)
            if !fuser.stages.isEmpty { log.write("halves:\(fuser.stages)") }
            return .yes(space: space)
        case .cancelled: return .cancelled
        case .failed(_, let asBefore): return .no(asBefore: asBefore)
        }
    }
#if DEBUG
    /// For the overview test, which drops things without a pointer.
    func model(_ display: String) -> OverviewModel? { boards.first { $0.display == display }?.panel.model }
    func drop(_ item: DragItem, from: String, to: String, _ place: DropPlace) -> Bool { link.onMove(item, from, to, place) }
    func joinable(_ item: DragItem, from: String, to: String) -> Set<String> { link.joinable(item, from, to) }
#endif
    /// The end of a join: the pair has the place of the app that was there, and its Space shows.
    @MainActor private func afterJoining(_ pair: String, at tile: String, _ space: Int, pid: pid_t) async -> After {
        services.placePair(pair, at: tile, on: display)
        let there = await settle(on: space)
        if !there { log.write("after the join: not on its Space") }
        if there { NSRunningApplication(processIdentifier: pid)?.activate(options: []) }
        return there ? .leave : .stay(nil)
    }
    /// The tiles that this app can join: those with one app that fills this display.
    private func joinable(_ id: String) -> Set<String> {
        if overview.model.tiles.contains(where: { $0.id == id }), window(place(id, spaces.snapshot(display: display))) == nil { return [] }
        return joinable(id, on: active)
    }
    private func joinable(_ id: String, on b: Board) -> Set<String> {
        guard canJoin else { return [] }
        let s = spaces.snapshot(display: b.display), tiles = b.panel.model.tiles
        return Set(tiles.map(\.id).filter { JoinAim.canJoin(id, $0) && window(place($0, s)) != nil })
    }
    private func window(_ p: FullScreenPlace?) -> PairWindow? {
        guard let p, p.apps.count == 1 else { return nil }
        return p.apps[0].window.map { PairWindow(id: $0.id, pid: $0.pid) }
    }
    /// An app from the lower row becomes full screen first; macOS joins only full-screen Spaces this way.
    private func join(_ id: String, window item: Int?, to tile: String, _ side: PairSide) {
        let m = overview.model
        guard let s = readyToMerge(), let b = window(place(tile, s)), let pair = TileID.of([id, tile]), canJoin else { log.write("join not started"); m.carryBack(); return }
        let isUp = m.tiles.contains { $0.id == id }, up = isUp ? window(place(id, s)) : nil
        var target: FullScreenMaker.Target?
        if !isUp, let pid = groupPIDs[id] {
            let element = item.flatMap(raiser.element)
            if item == nil || element != nil { target = .init(pid: pid, window: item == nil ? frontWindows[id] : nil, element: element) }
        }
        guard up != nil || target != nil else { log.write("join not started: no window"); m.carryBack(); return }
        let stops = maker.cancels
        m.joinsFast = joinsFast
        merge({ m.startJoining(id, to: tile, side, "Joining both apps on one screen…  Click to stop.") }) { [self] in
            // The overview is opaque by then.
            await maker.pause(0.22)
            var a = up, wasMade = false
            if let target {
                switch await maker.make(target, on: display) {
                case .done(let space):
                    wasMade = true
                    _ = await maker.wait(1.5) { self.spaces.snapshot(display: self.display).current?.id == space }
                    a = spaces.snapshot(display: display).here?.spaces.first { $0.id == space }?.windows.first.map { PairWindow(id: $0.id, pid: $0.pid) }
                    log.write("join: full screen first ms=\(Int((now - began) * 1000))")
                    await maker.pause(0.6)          // macOS still moves things
                case .cannot: return .stay(.init("This window has no full screen, so it cannot share one."))
                case .cancelled: return .stay(nil)
                case let o: log.write("join: \(o)"); return .stay(.init("Full screen did not work. You can try again."))
                }
            }
            guard let a else { return .stay(.init("macOS did not join them.")) }
            if maker.cancels != stops { return .stay(nil) }
            switch await fuse(a, b, side, name: "\(id) to \(tile)") {
            case .yes(let space): return await afterJoining(pair, at: tile, space, pid: a.pid)
            case .cancelled: return .stay(nil)
            case .no(asBefore: true): return .stay(.init(wasMade ? "macOS did not join them. The app has its own screen now." : "macOS did not join them. Nothing was changed."))
            case .no: return .stay(.init("macOS did not join them. The order of your screens may have changed."))
            }
        }
    }
    /// Leaving Mission Control, macOS may go back to the Space where it was opened. That one is gone by then, and the desktop is what remains.
    @MainActor private func settle(on space: Int) async -> Bool {
        var still = 0
        for n in 1...40 {
            still = spaces.snapshot(display: display).current?.id == space ? still + 1 : 0
            if still >= 4 { return true }
            if still == 0, n % 10 == 0 {
                log.write("macOS left the shared Space, going there again")
                await withCheckedContinuation { c in
                    var c: CheckedContinuation<Void, Never>? = c
                    let go = { c?.resume(); c = nil }
                    jumper.visit(space, on: display) { _ in go() }
                    // If something else cancels the visit, it never answers.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { go() }
                }
            }
            await maker.pause(0.04)
        }
        return false
    }
    private func splitPair(_ id: String) {
        guard let s = readyToMerge(), let apps = place(id, s)?.apps, apps.count == 2, let a = apps[0].window, let b = apps[1].window else { log.write("split not started"); return }
        merge({ self.overview.model.startMerging([id], "Giving each app its own screen…") }) { [self] in
            await maker.pause(0.22)
            let world = PairSplitter(maker: maker, spaces: spaces, display: display, pair: [PairWindow(id: a.id, pid: a.pid), PairWindow(id: b.id, pid: b.pid)])
            let o = await PairMaker.split(PairWindow(id: a.id, pid: a.pid), PairWindow(id: b.id, pid: b.pid), in: world)
            log.write("split \(id): \(o) ms=\(Int((now - began) * 1000))\(world.stages)")
            switch o {
            case .done, .refused: return .stay(nil)
            case .undone: return .stay(world.isStopped ? nil : .init("That did not work. Nothing was changed."))
            case .stuck: return .stay(.init("That did not work, and a window may have left full screen. Drag it up to put it back."))
            }
        }
    }
    private func readyToMerge() -> SpaceReader.Snapshot? {
        guard WindowRaiser.isTrusted else {
            overview.model.carryBack(.init("This needs \(Permission.control).", offersPermission: true))
            return nil
        }
        return maker.isRunning || isMerging || isLeaving ? nil : spaces.snapshot(display: display)
    }
    private func place(_ tile: String, _ s: SpaceReader.Snapshot) -> FullScreenPlace? {
        let all = s.places(ofTile: tile)
        return all.first { $0.space == s.current?.id } ?? all.first
    }
    private enum After { case leave, stay(OverviewModel.Notice?) }
    private var began: TimeInterval = 0
    /// The overview covers it, opaque, and stays unless there is a new Space to show.
    private func merge(_ show: () -> Void, _ work: @escaping @MainActor () async -> After) {
        let m = overview.model
        isMerging = true
        began = now
        trip.travelled()
        jumper.cancelPending()
        pictures.pause()
        withAnimation(.snappy(duration: 0.22), show)
        boards.forEach { $0.panel.model.cover() }
        overview.host.watch("the work", limit: 12)
        Task { @MainActor in
            let after = await work()
            isMerging = false; joiner = nil
            guard overview.isOpen else { return }
            if case .leave = after {
                end("done")
                return
            }
            boards.forEach { $0.panel.model.finishWorking() }
            if case .stay(let notice) = after { m.carryBack(notice) }
            guard NSScreen.with(uuid: display) != nil else { m.isTravelling = false; close("display gone"); return }
            withAnimation(.snappy(duration: 0.18)) { boards.forEach(fill) }
            // macOS gives the keyboard to an app now; that must not close the overview.
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard overview.isOpen, m.working == nil else { return }
            overview.takeKeyboard()
            for b in boards { b.panel.model.isTravelling = false; b.panel.model.uncover() }
            services.refreshPictures(spaces.snapshot(display: display))
        }
    }

    // MARK: From one display to another

    /// Dropped on the overview of another display: in its row for full screen, below as an ordinary window. True once it is on its way.
    private func move(_ item: DragItem, from: String, to: String, _ place: DropPlace) -> Bool {
        guard let a = boards.first(where: { $0.display == from }), let b = boards.first(where: { $0.display == to }), let screen = NSScreen.with(uuid: to) else { return false }
        let source = a.panel.model, m = b.panel.model
        let element = item.window.flatMap(raiser.element)
        guard choose(b), !isBusy else { return false }
        func refuse(_ n: OverviewModel.Notice) -> Bool { m.carryBack(n); return false }
        guard WindowRaiser.isTrusted else { return refuse(.init("Moving a window needs \(Permission.control).", offersPermission: true)) }
        let target: FullScreenMaker.Target
        if item.isTile {
            guard let p = self.place(item.id, spaces.snapshot(display: from)), let w = p.apps.first?.window, p.apps.count == 1 || place != .below && SpaceCarrier.isOffered else { return refuse(.init("This cannot move to another display.")) }
            target = .init(pid: w.pid, window: w.id, element: nil, fullScreenSpace: p.space)
        } else {
            guard let pid = a.groupPIDs[item.id], item.window == nil || element != nil else { return false }
            target = .init(pid: pid, window: item.window == nil ? a.frontWindows[item.id] : element.flatMap(FullScreenMaker.number), element: element)
        }
        guard let window = target.window, let tile = source.tiles.first(where: { $0.id == item.id && item.isTile }) ?? source.groups.first(where: { $0.id == item.id }).map({
            TileModel(id: $0.id, name: $0.name, icon: $0.icon, tint: RGB(0.5, 0.5, 0.5)) }) else { return false }
        var order: [String]?
        let isPair = TileID.isPair(item.id)
        if case .join(let there, let side) = place { return moveAndJoin(item, target, tile, from: from, to: to, there, side, source, m) }
        if case .row(let gap) = place { order = m.tiles.contains { $0.id == item.id } ? m.tiles.map(\.id) : TileOrder.inserting(item.id, at: gap, into: m.tiles.map(\.id)) }
        merge({ source.depart(item); m.arrive(tile, at: place, "Moving \(tile.name) to \(m.displayName ?? screen.localizedName)…  Click to stop.") }) { [self] in
            // Both overviews are opaque by then.
            await maker.pause(0.22)
            // If it shows, its display goes back to what it showed before, not to a neighbour.
            let back = target.fullScreenSpace.flatMap { services.goal(leaving: $0, on: from) }
            // From full screen to full screen the whole Space goes over, if macOS takes that. Else the window goes the long way.
            if let order, let space = target.fullScreenSpace, SpaceCarrier.isOffered {
                let i = order.firstIndex(of: item.id) ?? 0, there = spaces.snapshot(display: to), carrier = SpaceCarrier(maker: maker, spaces: spaces)
                func neighbour(_ at: Int) -> Int? { order.indices.contains(at) ? self.place(order[at], there)?.space : nil }
                let o = await carrier.carry(space, from: from, to: to, after: neighbour(i - 1), before: neighbour(i + 1), back: back)
                log.write("move \(item.id) \(from.prefix(4)) to \(to.prefix(4)), whole Space: \(o) ms=\(Int((now - began) * 1000))\(carrier.stages)")
                if o == .done {
                    services.reorder(order, on: to)
                    await maker.finish(on: space, pid: target.pid, display: to)
                    return .leave
                }
            }
            // One window after the other would first have to be split.
            if isPair { return .stay(.init("They could not be moved together. Split them first, then each can move.")) }
            let mover = WindowMover(maker: maker, spaces: spaces, window: target, id: window, from: from, to: to, back: back, desktop: { [jumper] in jumper.desktop(of: $0) ?? $0.order.first(where: $0.desktopIDs.contains) })
            let o = await WindowMove.run(fullScreen: order != nil, in: mover)
            await mover.goHome(.source)
            if o != .done { await mover.goHome(.target) }
            log.write("move \(item.id) \(from.prefix(4)) to \(to.prefix(4)), \(order == nil ? "window" : "full screen"): \(o) ms=\(Int((now - began) * 1000))\(mover.stages)")
            switch o {
            case .done:
                guard let order, let space = mover.space else { return .stay(nil) }
                services.reorder(order, on: to)
                if mover.isStopped { return .stay(nil) }
                await maker.finish(on: space, pid: target.pid, display: to)
                return .leave
            case .cannot: return .stay(.init("This window has no full screen. Drop it below the row instead."))
            case .undone: return .stay(mover.isStopped ? nil : .init("It could not be moved. Nothing was changed."))
            case .stuck: return .stay(.init("It could not be moved, and it may not be as it was before."))
            }
        }
        return true
    }

    /// Dropped on a full-screen app of another display: the whole Space goes over, then the two are joined there.
    private func moveAndJoin(_ item: DragItem, _ target: FullScreenMaker.Target, _ own: TileModel, from: String, to: String, _ there: String, _ side: PairSide, _ source: OverviewModel, _ m: OverviewModel) -> Bool {
        guard let space = target.fullScreenSpace, let window = target.window, let pair = TileID.of([item.id, there]),
              let p = place(there, spaces.snapshot(display: to)), let b = self.window(p) else { m.carryBack(.init("These two cannot share a screen.")); return false }
        let a = PairWindow(id: window, pid: target.pid), stops = maker.cancels
        m.joinsFast = true
        merge({ source.depart(item); m.arrive(own, at: .join(there, side), "Joining both apps on \(m.displayName ?? "this display")…  Click to stop.") }) { [self] in
            await maker.pause(0.22)
            let carrier = SpaceCarrier(maker: maker, spaces: spaces)
            let o = await carrier.carry(space, from: from, to: to, after: p.space, back: services.goal(leaving: space, on: from))
            log.write("move \(item.id) \(from.prefix(4)) to \(to.prefix(4)) to join, whole Space: \(o) ms=\(Int((now - began) * 1000))\(carrier.stages)")
            guard o == .done else { return .stay(.init("It could not be moved. Nothing was changed.")) }
            let moved = OverviewModel.Notice("It moved, but macOS did not join them.")
            if maker.cancels != stops { return .stay(nil) }
            // Both are there, each alone in its Space.
            switch await fuse(a, b, side, name: "\(item.id) to \(there)") {
            case .yes(let space): return await afterJoining(pair, at: there, space, pid: a.pid)
            case .cancelled: return .stay(nil)
            case .no: return .stay(moved)
            }
        }
        return true
    }

    /// A full-screen window was closed, minimised or lowered. The display shows what it showed before, still behind the overview.
    @MainActor private func settle(after action: FullScreenMaker.Action, start: Int?, back: Int?, gone: Int) async {
        func now() -> SpaceReader.Snapshot { spaces.snapshot(display: display) }
        // The window that was in front went down to the desktop: there it can be seen, so the display stays there.
        if action == .leaveFullScreen { if start == gone { trip.moved(to: now().current?.id) }; return }
        // Something else showed: that stays. Else what showed before. Of a pair the other app remains, in the same Space or in a new one
        // that macOS shows by itself; then there is nothing to go back to.
        guard let goal = start != gone ? start : back else { if !now().order.contains(gone) { trip.moved(to: now().current?.id) }; return }
        // The Space goes a moment after its window.
        if start == gone { _ = await maker.wait(1.5) { !now().order.contains(gone) } } else { await maker.pause(0.25) }
        guard now().order.contains(goal) else { trip.moved(to: now().current?.id); return }
        trip.moved(to: goal)
        // macOS may still be on its way to the Space that it chose.
        for _ in 0..<2 where now().current?.id != goal {
            let ok = await maker.go(goal, on: display)
            log.write("back to Space \(goal): \(ok)")
            await maker.pause(0.25)
        }
    }
    private func isPair(_ space: Int) -> Bool { spaces.snapshot(display: display).here?.spaces.first { $0.id == space }.map { $0.windows.count > 1 } ?? false }
    /// Close, minimise or leave full screen, for one window. The overview stays open and shows the result.
    private func act(_ action: FullScreenMaker.Action, on t: OverviewModel.Target) {
        let m = overview.model
        guard WindowRaiser.isTrusted else {
            m.carryBack(.init("This needs \(Permission.control).", offersPermission: true))
            return
        }
        guard !maker.isRunning, !isMerging, !isLeaving, let screen = NSScreen.with(uuid: display) ?? .underCursor else { return }
        let id: String, target: FullScreenMaker.Target
        var alsoLeaves: SpaceWindow?         // the other window of a pair that goes down as a whole
        func place(_ tile: String) -> FullScreenPlace? { self.place(tile, spaces.snapshot(screen: screen)) }
        switch t {
        case .tile(let tile):
            // Close and minimise of a pair name one of its apps, see below.
            guard let p = place(tile), let w = p.apps.first?.window, action == .leaveFullScreen || !TileID.isPair(tile) else { return }
            id = tile
            target = .init(pid: w.pid, window: w.id, element: nil, fullScreenSpace: p.space)
            if TileID.isPair(tile) { alsoLeaves = p.apps.last?.window }
        case .part(let tile, let app):
            guard let p = place(tile), let w = p.apps.first(where: { $0.id == app })?.window else { return }
            id = app
            target = .init(pid: w.pid, window: w.id, element: nil, fullScreenSpace: p.space)
        case .group(let app):
            guard let g = m.groups.first(where: { $0.id == app }), let pid = groupPIDs[app], let window = frontWindows[app] else { return }
            if g.count > 1 { if m.expandedGroup != app { selectGroup(app) }; return }       // which one? show the list
            id = app
            target = .init(pid: pid, window: window, element: nil)
        case .window(let i):
            guard let app = m.expandedGroup, let pid = groupPIDs[app], let element = raiser.element(i) else { return }
            id = app
            target = .init(pid: pid, window: nil, element: element)
        }
        var shown = t
        if action == .leaveFullScreen, let tile = m.tiles.first(where: { $0.id == id }) { m.lower(tile); shown = .group(id) }
        m.working = shown; m.isTravelling = true
        overview.host.watch("\(action)", limit: 4)
        if target.element == nil { trip.travelled() }
        jumper.cancelPending()
        // Only what is full screen makes macOS go elsewhere.
        let travels = target.fullScreenSpace != nil
        let start = spaces.snapshot(display: display).current?.id, wasPair = target.fullScreenSpace.map(isPair) ?? false, back = wasPair ? nil : target.fullScreenSpace.flatMap { services.goal(leaving: $0, on: display) }
        if travels { m.cover() }
        Task { @MainActor in
            let began = now
            if travels { await maker.pause(0.2); guard overview.isOpen else { return } }
            var outcome = await maker.perform(action, target, on: display)
            // macOS leaves the other window full screen, in the same Space or a new one.
            if case .done = outcome, let w = alsoLeaves, !maker.isCancelled,
               let space = spaces.snapshot(screen: screen).placesAnywhere.first(where: { $0.apps.contains { $0.window?.id == w.id } })?.space {
                outcome = await maker.perform(action, .init(pid: w.pid, window: w.id, element: nil, fullScreenSpace: space), on: display)
            }
            log.write("\(action) \(id): \(outcome) ms=\(Int((now - began) * 1000))\(maker.stages)")
            guard overview.isOpen, m.working == shown else { return }
            if let gone = target.fullScreenSpace, case .done = outcome { await settle(after: action, start: start, back: back, gone: gone) }
            guard overview.isOpen, m.working == shown else { return }
            if outcome == .needsAnswer {        // unsaved changes, most likely: the app's own question must be seen
                close("the app asks")
                if let app = NSRunningApplication(processIdentifier: target.pid) { app.activate(options: []) }
                return
            }
            m.finishWorking()
            withAnimation(.snappy(duration: 0.18)) { boards.forEach(fill) }
            if case .window = t, m.expandedGroup == id { loadWindows(of: id) }
            switch (outcome, action) {
            case (.cannot, .close): m.carryBack(.init("This window cannot be closed from here."))
            case (.cannot, .minimize): m.carryBack(.init("This window cannot be minimised."))
            case (.cannot, _): m.carryBack(.init("This window cannot leave full screen."))
            case (.failed, _): m.carryBack(.init("That did not work. You can try again."))
            default: break
            }
            // macOS gives the keyboard to another app now; that must not close the overview.
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard overview.isOpen, m.working == nil else { return }
            overview.takeKeyboard()
            m.isTravelling = false
            m.uncover()
            services.refreshPictures(spaces.snapshot(screen: screen))
        }
    }
}
