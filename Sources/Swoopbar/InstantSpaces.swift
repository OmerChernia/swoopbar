import AppKit
import CDockSwipe
import SwoopbarCore

/// Moves between Spaces without the slide, by posting Dock swipes with no travel. Needs Accessibility.
final class InstantSpaces {
    private let spaces: SpaceReader
    private let log: DiagnosticLog
    private var gate = BurstGate()
    private var timer: Timer?
    private var waiting: (target: Int, display: String?, done: (Bool, Int) -> Void)?      // only the newest request waits
    private var running: ((Bool, Int) -> Void)?
    private var display: String?         // of the burst that runs
    private var began: TimeInterval = 0
    private var seen: [Int] = []         // Spaces reported on the way
    private var target = 0
    private var late: LateWatch?
    private var origins = SpaceOrigins()
    private var displaysChangedAt: TimeInterval?
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    init(spaces: SpaceReader, log: DiagnosticLog) { self.spaces = spaces; self.log = log }

    static var isSupported: Bool { ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 }
    static var isAllowed: Bool { isSupported && AXIsProcessTrusted() }

    /// Call on every Space change and when displays come or go. Only for the log.
    func note(displaysChanged: Bool = false) {
        if displaysChanged { displaysChangedAt = now }
        origins.note(spaces.snapshot(display: nil).all, at: now)
    }

    /// `done` gets whether the Space arrived and after how many ms; false at once for a waiting request that a newer one replaces.
    func go(to space: Int, on display: String?, done: @escaping (Bool, Int) -> Void) {
        let replaced = waiting
        waiting = (space, display, done)
        replaced?.done(false, 0)
        tick()
        guard timer == nil, waiting != nil || running != nil else { return }
        let t = Timer(timeInterval: 0.01, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        if let done = running {
            let current = spaces.snapshot(display: display).current?.id
            if let current, seen.last != current { seen.append(current) }
            let result = gate.check(current: current, at: now)
            if result == .waiting { return }
            if seen.count > 2 { log.write("instant: passed \(seen)") }
            running = nil
            if result == .failed {
                log.write("instant: not there after \(Int((now - began) * 1000)) ms, passed \(seen)")
                late = LateWatch(target: target, startedAt: began)
            }
            done(result == .arrived, Int((now - began) * 1000))
        }
        if waiting != nil, gate.mayStart(at: now) { start() }
        if let watch = late, let text = watch.check(current: spaces.snapshot(display: display).current?.id, at: now) { log.write("instant: \(text)"); late = nil }
        if waiting == nil, running == nil, late == nil { timer?.invalidate(); timer = nil }
    }

    private func start() {
        guard let (target, display, done) = waiting else { return }
        waiting = nil
        if late != nil { log.write("instant: a new jump, no longer watching for the late one"); late = nil }
        let s = spaces.snapshot(display: display)        // the order as it is right now
        self.display = display
        guard let current = s.current?.id, let steps = SpaceSteps.between(current, target, in: s.order) else {
            log.write("instant: Space \(target) not found"); done(false, 0); return
        }
        if steps == 0 { done(true, 0); return }
        // The Dock moves the display under the pointer; from another one the steps would go to the wrong place.
        guard spaces.snapshot(screen: .underCursor).display == s.display else { log.write("instant: the pointer is on another display"); done(false, 0); return }
        guard !Self.missionControlIsOpen else { log.write("instant: Mission Control is open"); done(false, 0); return }
        let natural = UserDefaults.standard.object(forKey: "com.apple.swipescrolldirection") as? Bool ?? true
        let sign = Int32(SpaceSteps.eventSign(steps: steps, naturalScrolling: natural))
        began = now
        self.target = target
        origins.note(s.all, at: now)
        let moved = origins.movedAgo(target, at: now).map { ", target came from another display \(Int($0)) s ago" } ?? ""
        let changed = displaysChangedAt.map { ", displays changed \(Int(now - $0)) s ago" } ?? ""
        seen = [current]
        var posted = 0
        while posted < abs(steps), ws_post_dock_swipe(sign) { posted += 1 }
        log.write("instant: \(steps) steps from \(current) to \(target), posted \(posted), order \(s.order), swipes took \(Int((now - began) * 1000)) ms\(moved)\(changed)")
        guard posted > 0 else { done(false, 0); return }
        gate.start(target: target, steps: steps, at: now)
        running = done
    }

    static var missionControlIsOpen: Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return MissionControl.isOpen(dockLayers: list.filter { $0[kCGWindowOwnerName as String] as? String == "Dock" }
            .compactMap { $0[kCGWindowLayer as String] as? Int })
    }
}
