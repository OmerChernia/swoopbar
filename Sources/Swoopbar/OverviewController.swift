import AppKit
import SwiftUI
import SwoopbarCore
import SwoopbarUI

/// The overview: what it lists, where a click goes, and full screen, close and minimise.
final class OverviewController: UsesServices {
    let services: Services
    let overview = OverviewPanel()
    private let raiser = WindowRaiser()
    private var groupPIDs: [String: pid_t] = [:]
    private var frontWindows: [String: Int] = [:]        // frontmost regular window of each app
    private var overviewTimer: Timer?
    /// Two screens are being joined, or one split. Nothing may open or close the overview until it is over.
    private(set) var isMerging = false
    private var joiner: SpacesJoiner?
    private(set) var isLeaving = false      // a choice was made; the panel stays only until the new Space is there
    private var trip = OverviewTrip()
    private var display = ""                  // where it is open; "" when Spaces cannot be read
    private var tripApp: NSRunningApplication?        // had the keyboard when the overview opened
    /// Open, and nothing chosen yet.
    var isUp: Bool { overview.isOpen && !isLeaving }

    init(_ services: Services) {
        self.services = services
        overview.host.log = { [log = services.log] in log.write($0) }
        connect()
    }
    func spaceChanged() { if !overview.model.isFrozen { overview.host.check("on a new Space") } }
    func displaysChanged() { if overview.isOpen { close("displays changed") } }
    func showPicture(_ p: NSImage?, of id: PictureKey) {
        guard isUp else { return }
        let m = overview.model
        if id.display == display { if let i = m.tiles.firstIndex(where: { $0.id == id.tile }) { m.tiles[i].setPicture(p, of: id.app) } }
        else if let d = m.others.firstIndex(where: { $0.id == id.display }), let i = m.others[d].tiles.firstIndex(where: { $0.id == id.tile }) { m.others[d].tiles[i].setPicture(p, of: id.app) }
    }

    private func connect() {
        let m = overview.model
        m.chosenColor = { [weak self] in self?.preferences.color(for: $0) }
        m.onClose = { [weak self] in self?.close($0) }
        m.onTile = { [weak self] id in self?.leave("tile \(id)") { self?.jumper.jump(to: id, on: self?.display, landed: $0) } }
        m.onElsewhere = { [weak self] other, id, onDesktop in
            guard let self, let screen = NSScreen.with(uuid: other) else { return }
            self.leave("\(id) on display \(other.prefix(4))") { landed in
                screen.takePointer()
                // A moment, so that the Dock knows where the pointer is.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [jumper = self.jumper] in jumper.jump(to: id, on: other, onDesktop: onDesktop, landed: landed) }
            }
        }
        m.onReorder = { [weak self] ids in
            guard let self else { return }
            self.services.reorder(ids, on: self.display)
            let selected = m.tiles.indices.contains(m.current) ? m.tiles[m.current].id : nil
            let byID = Dictionary(uniqueKeysWithValues: m.tiles.map { ($0.id, $0) })
            m.tiles = ids.compactMap { byID[$0] }
            m.current = m.tiles.firstIndex { $0.id == selected } ?? 0
        }
        m.onColor = { [weak self] id, color in
            guard let self else { return }
            self.preferences.setColor(color, for: id)
            m.tiles = m.tiles.map(self.services.recolored)
            for d in m.others.indices { m.others[d].tiles = m.others[d].tiles.map(self.services.recolored) }
        }
        m.onGroup = { [weak self] id in self?.selectGroup(id) }
        m.onActivateGroup = { [weak self] id in self?.leave("app \(id)") { self?.jumper.jump(to: id, on: self?.display, onDesktop: true, landed: $0) } }
        m.onWindow = { [weak self] window in
            guard let self, let id = m.expandedGroup, let pid = self.groupPIDs[id] else { return }
            guard let element = self.raiser.element(window) else { return }
            self.leave("window of \(id)") { self.jumper.jump(to: id, on: self.display, onDesktop: true, raise: { [weak self] in self?.raiser.raise(element, pid: pid) }, landed: $0) }
        }
        m.onFullScreen = { [weak self] id, window, gap in self?.makeFullScreen(id, window: window, gap: gap) }
        m.onLower = { [weak self] id in self?.act(.leaveFullScreen, on: .tile(id)) }
        m.onAction = { [weak self] a, t in self?.act(a == .close ? .close : .minimize, on: t) }
        m.joinable = { [weak self] in self?.joinable($0) ?? [] }
        m.onJoin = { [weak self] id, window, tile, side in self?.join(id, window: window, to: tile, side) }
        m.onSplit = { [weak self] id in self?.splitPair(id) }
        m.onAskPermission = { [weak self] in self?.close("permission"); WindowRaiser.askPermission() }
    }

    func open(_ reason: String) {
        guard !isMerging else { return }
        guard let screen = NSScreen.underCursor else { log.write("no screen for the overview"); return }
        let m = overview.model
        let s = spaces.snapshot(screen: screen)
        display = s.display
        if !s.others.isEmpty { log.write("overview on display \(display.prefix(4)) of \(s.all.count)") }
        trip.open(at: s.current?.id)
        tripApp = NSWorkspace.shared.frontmostApplication
        fill(screen)
        m.offersJoining = SpacesJoiner.isOffered
        m.tintOpacity = services.tintOpacity
        m.paletteTile = nil; m.expandedGroup = nil; m.windowList = .loading
        isLeaving = false
        overview.show(on: screen, reason: reason)
        services.refreshPictures(s)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            if InstantSpaces.missionControlIsOpen { self?.log.write("Mission Control opened together with the overview, front was \(self?.tripApp?.bundleIdentifier ?? "-")") }
        }
        overviewTimer?.invalidate()
        let timer = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in
            guard let self, self.overview.isOpen, !m.isFrozen else { return }
            self.fill(screen)
        }
        RunLoop.main.add(timer, forMode: .common)
        overviewTimer = timer
    }
    /// What is open right now. Sets only what changed, so that nothing is drawn again for no reason.
    private func fill(_ screen: NSScreen) {
        let t = services.currentTiles(screen: screen), m = overview.model
        let windows = spaces.desktopWindows(t.snapshot), groups = WindowGroup.group(windows)
        groupPIDs = Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0.pid) })
        frontWindows = Dictionary(windows.filter(\.isVisible).map { ($0.bundleID, $0.id) } + windows.map { ($0.bundleID, $0.id) }) { first, _ in first }
        let tiles = services.models(t.tiles, in: t.snapshot, windows: windows)
        let boxes = boxes(groups)
        fillOthers(t.snapshot)
        if m.tiles != tiles { m.tiles = tiles }
        if m.current != t.start { m.current = t.start }
        guard m.groups != boxes else { return }
        let count = m.groups.first { $0.id == m.expandedGroup }?.count
        m.groups = boxes
        guard let id = m.expandedGroup else { return }
        if let now = boxes.first(where: { $0.id == id }) {
            if now.count != count, case .items = m.windowList { loadWindows(of: id) }
        } else { m.expandedGroup = nil }
    }
    private func boxes(_ groups: [SwoopbarCore.WindowGroup]) -> [GroupModel] {
        groups.map { GroupModel(id: $0.id, name: catalog.name($0.id), icon: catalog.icon($0.id), count: $0.count, isDimmed: $0.visibleCount == 0) }
    }
    /// The displays without the pointer, from left to right. None when all displays share their Spaces.
    private func fillOthers(_ s: SpaceReader.Snapshot) {
        let m = overview.model
        let screens = NSScreen.screens.sorted { $0.frame.minX < $1.frame.minX }.filter { d in s.all.contains { $0.display == d.uuid } }
        guard screens.count > 1 else {
            if m.displayName != nil { m.displayName = nil }
            if !m.others.isEmpty { m.others = [] }
            return
        }
        let names = DisplayNames.unique(screens.map(\.localizedName))
        var mine: String?, others: [DisplayModel] = []
        for (screen, name) in zip(screens, names) {
            guard let id = screen.uuid else { continue }
            if id == s.display { mine = name; continue }
            let t = services.currentTiles(display: id)
            let windows = spaces.desktopWindows(t.snapshot)
            others.append(DisplayModel(id: id, name: name, tiles: services.models(t.tiles, in: t.snapshot, windows: windows), current: t.start,
                                       groups: boxes(WindowGroup.group(windows))))
        }
        if m.displayName != mine { m.displayName = mine }
        if m.others != others { m.others = others }
    }
    func leave(_ reason: String, _ jump: (@escaping () -> Void) -> Void) {
        guard !isLeaving, !isMerging else { return }
        isLeaving = true
        overviewTimer?.invalidate(); overviewTimer = nil
        maker.cancel()
        raiser.forget()
        _ = trip.close(cancelled: false)
        services.cover(with: overview.host, hide: { [weak self] in self?.overview.hide(reason); self?.isLeaving = false }, jump)
    }
    func close(_ reason: String) {
        if isMerging { log.write("stop asked: \(reason)"); joiner?.cancel(); maker.cancel(); return }
        isLeaving = false
        overviewTimer?.invalidate(); overviewTimer = nil
        maker.cancel()
        overview.hide(reason)
        raiser.forget()
        // Without a choice, back to where the overview was opened.
        let cancelled = ["escape", "click outside", "thumb click"].contains(reason)
        guard let home = trip.close(cancelled: cancelled) else { return }
        let app = tripApp
        jumper.visit(home, on: display) { arrived in if arrived { app?.activate(options: []) } }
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
        raiser.windows(pid: pid) { [weak self] items in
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
        guard let screen = NSScreen.with(uuid: display) ?? .underCursor else { m.carryBack(); return }
        trip.travelled()
        m.cover()
        Task { @MainActor in
            let began = now
            // Opaque first, so that the desktop does not flash behind it.
            await maker.pause(0.2)
            guard overview.isOpen else { return }
            let outcome = await maker.make(target)
            log.write("full screen \(id): \(outcome) ms=\(Int((now - began) * 1000))")
            if case .done(let space) = outcome {
                services.reorder(wanted, on: display)
                if maker.isCancelled { return }
                await maker.finish(on: space, pid: pid)
                if maker.isCancelled { return }
                // The overview stays: the next thing may well be to join it to another app. The tile is where it was dropped.
                m.isTravelling = true
                m.land()
                fill(NSScreen.with(uuid: display) ?? screen)
                await maker.pause(0.45)
                guard overview.isOpen else { return }
                overview.takeKeyboard()
                m.isTravelling = false
                m.uncover()
                services.refreshPictures(spaces.snapshot(display: display))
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

    /// The tiles that this app can join: those with one app that fills this display.
    private func joinable(_ id: String) -> Set<String> {
        guard SpacesJoiner.isOffered else { return [] }
        let s = spaces.snapshot(display: display), tiles = overview.model.tiles
        if tiles.contains(where: { $0.id == id }), window(place(id, s)) == nil { return [] }
        return Set(tiles.map(\.id).filter { JoinAim.canJoin(id, $0) && window(place($0, s)) != nil })
    }
    private func window(_ p: FullScreenPlace?) -> PairWindow? {
        guard let p, p.apps.count == 1 else { return nil }
        return p.apps[0].window.map { PairWindow(id: $0.id, pid: $0.pid) }
    }
    /// An app from the lower row becomes full screen first; macOS joins only full-screen Spaces this way.
    private func join(_ id: String, window item: Int?, to tile: String, _ side: PairSide) {
        let m = overview.model
        guard let s = readyToMerge(), let b = window(place(tile, s)), let pair = TileID.of([id, tile]), let work = SpacesJoiner(spaces: spaces, display: display) else { log.write("join not started"); m.carryBack(); return }
        let isUp = m.tiles.contains { $0.id == id }, up = isUp ? window(place(id, s)) : nil
        var target: FullScreenMaker.Target?
        if !isUp, let pid = groupPIDs[id] {
            let element = item.flatMap(raiser.element)
            if item == nil || element != nil { target = .init(pid: pid, window: item == nil ? frontWindows[id] : nil, element: element) }
        }
        guard up != nil || target != nil else { log.write("join not started: no window"); m.carryBack(); return }
        joiner = work
        merge({ m.startJoining(id, to: tile, side, "Joining both apps on one screen…  Click to stop.") }) { [self] in
            // The overview is opaque by then.
            await maker.pause(0.22)
            var a = up, wasMade = false
            if let target {
                switch await maker.make(target) {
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
            overview.letThrough(true)
            let o = await work.join(a, to: b, side: side)
            log.write("join \(id) to \(tile): \(o) ms=\(Int((now - began) * 1000))\(work.stages)")
            defer { overview.letThrough(false) }
            switch o {
            case .joined(let space):
                services.placePair(pair, at: tile, on: display)
                let there = await settle(on: space)
                if !there { log.write("after the join: not on its Space") }
                return there ? .leave : .stay(nil)
            case .cancelled: return .stay(nil)
            case .failed(_, asBefore: true): return .stay(.init(wasMade ? "macOS did not join them. The app has its own screen now." : "macOS did not join them. Nothing was changed."))
            case .failed: return .stay(.init("macOS did not join them. The order of your screens may have changed."))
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
        overview.host.watch("joining or splitting", limit: 12)
        Task { @MainActor in
            let after = await work()
            isMerging = false; joiner = nil
            guard overview.isOpen else { return }
            if case .leave = after {
                overviewTimer?.invalidate(); overviewTimer = nil; raiser.forget()
                _ = trip.close(cancelled: false)
                overview.hide("joined")
                return
            }
            m.finishWorking()
            if case .stay(let notice) = after { m.carryBack(notice) }
            guard let screen = NSScreen.with(uuid: display) else { m.isTravelling = false; close("display gone"); return }
            withAnimation(.snappy(duration: 0.18)) { fill(screen) }
            // macOS gives the keyboard to an app now; that must not close the overview.
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard overview.isOpen, m.working == nil else { return }
            overview.takeKeyboard()
            m.isTravelling = false
            m.uncover()
            services.refreshPictures(spaces.snapshot(display: display))
        }
    }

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
        case .elsewhere: return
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
        if travels { m.cover() }
        Task { @MainActor in
            let began = now
            if travels { await maker.pause(0.2); guard overview.isOpen else { return } }
            var outcome = await maker.perform(action, target)
            // macOS leaves the other window full screen, in the same Space or a new one.
            if case .done = outcome, let w = alsoLeaves, !maker.isCancelled,
               let space = spaces.snapshot(screen: screen).placesAnywhere.first(where: { $0.apps.contains { $0.window?.id == w.id } })?.space {
                outcome = await maker.perform(action, .init(pid: w.pid, window: w.id, element: nil, fullScreenSpace: space))
            }
            log.write("\(action) \(id): \(outcome) ms=\(Int((now - began) * 1000))\(maker.stages)")
            guard overview.isOpen, m.working == shown else { return }
            if outcome == .needsAnswer {        // unsaved changes, most likely: the app's own question must be seen
                close("the app asks")
                if let app = NSRunningApplication(processIdentifier: target.pid) { app.activate(options: []) }
                return
            }
            m.finishWorking()
            withAnimation(.snappy(duration: 0.18)) { fill(screen) }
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
