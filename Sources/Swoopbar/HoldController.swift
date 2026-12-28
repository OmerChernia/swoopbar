import AppKit
import SwoopbarCore
import SwoopbarUI

/// From a press to a jump: the strip, the selection, flicks and clicks. Does not care which device it is.
final class HoldController: UsesServices {
    let services: Services
    private let overview: OverviewController
    private let strip = StripPanel()
    private var holder: InputSource?         // whose hold this is; the other one is ignored meanwhile
    private var hold = HoldMachine()
    private var holdTiles: [Tile] = []
    private var holdModels: [TileModel]?     // made right after the press, long before the strip shows
    private var holdStart = 0
    private var holdScreen: NSScreen?        // chosen at the press; the pointer may leave it, the hold does not
    private var holdDisplay = ""
    private var holdTimer: Timer?
    private(set) var stripShown = false
    private var overviewWasOpen = false      // at the moment of the press
    var isHolding: Bool { hold.session != nil }

    init(_ services: Services, overview: OverviewController) {
        self.services = services; self.overview = overview
        strip.host.log = { [log = services.log] in log.write($0) }
    }
    func spaceChanged() { strip.host.check("on a new Space") }
    /// A display came or went: the list and the place of the strip are no longer right.
    func displaysChanged() {
        guard isHolding || strip.host.isOpen else { return }
        holder?.endHold(); endHold()
        strip.hide("displays changed")
    }
    func showPicture(_ p: NSImage?, of id: PictureKey) {
        if stripShown, id.display == holdDisplay, let i = strip.model.tiles.firstIndex(where: { $0.id == id.tile }) { strip.model.tiles[i].setPicture(p, of: id.app) }
    }

    func handle(_ e: InputEvent, from source: InputSource) {
        // Two screens are being joined or split: a press must not open, close or move anything.
        if overview.isMerging {
            if case .press = e { log.write("press ignored, joining") } else if case .tap = e { log.write("tap ignored, joining") }
            return
        }
        if hold.session != nil, let holder, holder !== source { return }
        holder = source
        switch e {
        case .press:
            if hold.resume(at: now) { log.write("press right after a release: bounce, hold goes on"); return }
            finishHold(force: true)
            beginHold()
        case .move(let dx, _):
            hold.move(dx: dx)
            updateStrip()
        case .release:
            hold.release(at: now)
            finishHold()
        case .cancelled: log.write("hold cancelled"); endHold()
        case .tap:
            log.write("trackpad tap")
            jumper.cancelPending(); maker.cancel()
            if overview.isUp { overview.close("thumb click") } else { overview.open("trackpad tap") }
        }
    }

    private func beginHold() {
        endHold()
        let screen = NSScreen.underCursor
        let t = services.currentTiles(screen: screen)
        // During a slide the screen still reports the old app; the jump target is the truth.
        let start = jumper.headingTo(on: t.snapshot.display).flatMap { id in t.tiles.firstIndex { $0.id == id } } ?? t.start
        jumper.cancelPending()
        maker.cancel()
        guard !t.tiles.isEmpty else { return }
        holdTiles = t.tiles
        holdStart = start
        overviewWasOpen = overview.isUp
        holdScreen = screen
        holdDisplay = t.snapshot.display
        log.write("\(holder is TrackpadSource ? "trackpad" : "press"), start tile \(t.tiles[start].id), front=\(AppJumper.frontApp) space=\(t.snapshot.current?.id ?? 0)\(t.snapshot.others.isEmpty ? "" : " display=\(holdDisplay.prefix(4)) of \(t.snapshot.all.count)")")
        hold.begin(HoldSession(count: t.tiles.count, start: start, units: StripSelection.unitsPerApp(sensitivity: holder is TrackpadSource ? preferences.trackpadSensitivity : preferences.sensitivity), at: now))
        let timer = Timer(timeInterval: 0.02, repeats: true) { [weak self] _ in self?.holdTick() }
        RunLoop.main.add(timer, forMode: .common)
        holdTimer = timer
        holdModels = nil
        let began = hold.session
        DispatchQueue.main.async { [weak self] in
            guard let self, began != nil, self.isHolding, self.holdModels == nil else { return }
            self.holdModels = self.services.models(t.tiles, in: t.snapshot)
        }
    }
    private func holdTick() {
        if overview.isMerging { holder?.endHold(); endHold(); return }
        finishHold()
        guard let h = hold.session else { endHold(); return }
        if h.isExpired(at: now) { log.write("hold expired"); holder?.endHold(); endHold() } else { updateStrip() }
    }
    private func finishHold(force: Bool = false) {
        guard let (h, outcome, releasedAt) = hold.finish(at: now, force: force) else { return }
        let tiles = holdTiles, showed = stripShown, display = holdDisplay
        if case .jump = outcome { stripShown = false }      // it goes away once the jump is over
        endHold()
        log.write("release after \(Int((releasedAt - h.startedAt) * 1000)) ms, sum \(Int(h.selection.sum)), \(outcome), waited \(Int((now - releasedAt) * 1000)) ms")
        switch outcome {
        case .click: if overviewWasOpen { overview.close("thumb click") } else { overview.open("thumb click") }
        case .stay: break
        case .jump(let i):
            guard let id = TileOrder.target(i, frozen: tiles, now: services.currentTiles(display: display).tiles) else {
                log.write("the app is gone, staying")
                if showed { strip.hide("app gone") }
                return
            }
            if overviewWasOpen, overview.overview.isOpen { overview.leave("jump", on: display) { [jumper] in jumper.jump(to: id, on: display, landed: $0) } }
            else { services.cover(with: strip.host, hide: { [strip] in strip.hide("jump over") }) { [jumper] in jumper.jump(to: id, on: display, landed: $0) } }
        }
    }
    private func updateStrip() {
        guard let h = hold.session else { return }
        let index = h.index(at: now)
        if stripShown {
            if strip.model.selected != index { strip.model.selected = index }
            return
        }
        guard h.shouldShow(at: now), let screen = holdScreen else { return }
        stripShown = true
        overview.close("strip")
        strip.model.tiles = holdModels ?? services.models(holdTiles, in: spaces.snapshot(display: holdDisplay))
        strip.model.tintOpacity = services.tintOpacity
        strip.model.current = holdStart
        strip.model.selected = index
        strip.show(on: screen, reason: "hold")
        services.refreshPictures(spaces.snapshot(display: holdDisplay))
    }
    private func endHold() {
        holdTimer?.invalidate(); holdTimer = nil
        hold.cancel()
        if stripShown { stripShown = false; strip.hide("hold ended") }
    }
}
