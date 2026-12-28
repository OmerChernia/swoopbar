import Foundation
import Testing
@testable import SwoopbarCore

@Suite struct DisplayMapTests {
    // A large one, a smaller one to the left and lower, one above, and one to the right, as macOS numbers them.
    private let main = CGRect(x: 0, y: 0, width: 3008, height: 1692)
    private let left = CGRect(x: -1512, y: -200, width: 1512, height: 982)
    private let above = CGRect(x: 300, y: 1692, width: 1920, height: 1080)
    private let right = CGRect(x: 3008, y: 300, width: 1080, height: 1920)
    private var all: [CGRect] { [main, left, above, right] }

    @Test func pointsGoThereAndBack() {
        for d in all {
            for p in [CGPoint(x: 0, y: 0), CGPoint(x: -500, y: 80), CGPoint(x: 1900, y: -300)] {
                #expect(DisplayMap.local(DisplayMap.global(p, in: d), in: d) == p)
            }
            #expect(DisplayMap.global(.zero, in: d) == CGPoint(x: d.midX, y: d.maxY))
        }
        // One step over the left edge of the large display is on the right edge of the small one, at another height from the top.
        let p = DisplayMap.global(CGPoint(x: -1505, y: 1000), in: main)
        #expect(DisplayMap.index(of: p, in: all) == 1)
        #expect(DisplayMap.local(p, in: left) == CGPoint(x: 755, y: 90))
    }
    @Test func everyPointHasOneDisplay() {
        #expect(DisplayMap.index(of: CGPoint(x: 0, y: 500), in: all) == 0 && DisplayMap.index(of: CGPoint(x: -1, y: 500), in: all) == 1)
        #expect(DisplayMap.index(of: CGPoint(x: 400, y: 1692), in: all) == 0 && DisplayMap.index(of: CGPoint(x: 400, y: 1693), in: all) == 2)
        #expect(DisplayMap.index(of: CGPoint(x: 3008, y: 1000), in: all) == 3)
        #expect(DisplayMap.index(of: CGPoint(x: -1, y: 1500), in: all) == nil)
    }
    @Test func aWindowKeepsItsSizeIfItFits() {
        let w = CGRect(x: 100, y: 200, width: 800, height: 600)
        for d in all where d != main {
            let f = DisplayMap.fit(w, from: main, to: d)
            #expect(f.size == w.size && d.contains(f), "\(d)")
        }
        #expect(DisplayMap.fit(CGRect(x: 0, y: 0, width: 800, height: 600), from: main, to: left).origin == left.origin)
        #expect(DisplayMap.fit(CGRect(x: 2208, y: 1092, width: 800, height: 600), from: main, to: left).maxX == left.maxX)
    }
    @Test func aWindowThatIsTooLargeShrinks() {
        for d in [left, above] { #expect(DisplayMap.fit(main, from: main, to: d) == d) }
        let tall = DisplayMap.fit(CGRect(x: 0, y: 0, width: 1500, height: 900), from: main, to: right)
        #expect(tall.width == 1080 && tall.height == 900 && right.contains(tall))
    }
    @Test func aWindowPartlyOffTheScreenComesBack() {
        for (x, y) in [(-700.0, -500.0), (2900, -500), (-700, 1600), (2900, 1600)] {
            for d in all { #expect(d.contains(DisplayMap.fit(CGRect(x: x, y: y, width: 800, height: 600), from: main, to: d))) }
        }
    }
    @Test func accessibilityCountsFromTheTop() {
        #expect(DisplayMap.flipped(main, height: 1692) == main)
        #expect(DisplayMap.flipped(above, height: 1692) == CGRect(x: 300, y: -1080, width: 1920, height: 1080))
        for d in all { #expect(DisplayMap.flipped(DisplayMap.flipped(d, height: 1692), height: 1692) == d) }
    }
}

/// One window and what macOS does with it, with things that go wrong.
@MainActor private final class World: MoveWorld {
    enum Fault: Hashable { case leave, put(MoveSide), putOnce(MoveSide), enter(MoveSide), enterOnce(MoveSide), restore }
    var side = MoveSide.source, isFullScreen: Bool, small: Bool, able = true
    var faults: Set<Fault>, log: [String] = [], stopAfter: String?, isStopped = false
    init(full: Bool = false, small: Bool = false, _ faults: Set<Fault> = []) { isFullScreen = full; self.small = small; self.faults = faults }
    private func note(_ s: String) { log.append(s); if s == stopAfter { isStopped = true } }
    func canBeFullScreen() async -> Bool { able }
    func isMinimized() async -> Bool { small }
    func setMinimized(_ on: Bool) async -> Bool { note(on ? "down" : "up"); if !on, faults.contains(.restore) { return false }; small = on; return true }
    func leave() async -> Bool { note("leave"); if faults.contains(.leave) { return false }; isFullScreen = false; return true }
    func enter(on s: MoveSide) async -> Bool {
        note("enter \(s)")
        if faults.contains(.enter(s)) || faults.remove(.enterOnce(s)) != nil { return false }
        #expect(side == s && !small); isFullScreen = true; return true
    }
    func put(on s: MoveSide) async -> Bool {
        note("put \(s)")
        if faults.contains(.put(s)) || faults.remove(.putOnce(s)) != nil { return false }
        #expect(!isFullScreen && !small); side = s; return true
    }
}

@MainActor @Suite struct WindowMoveTests {
    @Test func movesEveryKind() async {
        for (full, small) in [(false, false), (true, false), (false, true)] {
            for goal in [false, true] {
                let w = World(full: full, small: small)
                #expect(await WindowMove.run(fullScreen: goal, in: w) == .done)
                #expect(w.side == .target && w.isFullScreen == goal && !w.small)
            }
        }
    }
    @Test func aFailureEndsAsBefore() async {
        for (full, small) in [(false, false), (true, false), (false, true)] {
            for faults: Set<World.Fault> in [[.put(.target)], [.enter(.target)], [.leave], [.restore], [.put(.target), .putOnce(.source)], [.enter(.target), .enterOnce(.source)]] {
                let w = World(full: full, small: small, faults), o = await WindowMove.run(fullScreen: true, in: w)
                if o == .done { #expect(w.side == .target && w.isFullScreen) }
                else { #expect(o == .undone && w.side == .source && w.isFullScreen == full && w.small == small, "\(faults)") }
            }
        }
    }
    @Test func oneMoreTryForFullScreen() async {
        let w = World(full: true, [.enterOnce(.target)])
        #expect(await WindowMove.run(fullScreen: true, in: w) == .done)
    }
    @Test func aWindowWithoutFullScreenIsNotTouched() async {
        let w = World(); w.able = false
        #expect(await WindowMove.run(fullScreen: true, in: w) == .cannot && w.log.isEmpty)
        #expect(await WindowMove.run(fullScreen: false, in: w) == .done)
    }
    @Test func neverStopsHalfWay() async {
        for step in ["leave", "put target", "enter target"] {
            let w = World(full: true); w.stopAfter = step
            let o = await WindowMove.run(fullScreen: true, in: w)
            #expect(w.isFullScreen && (o == .done ? w.side == .target : o == .undone && w.side == .source), "\(step)")
        }
        let w = World(full: true); w.isStopped = true
        #expect(await WindowMove.run(fullScreen: true, in: w) == .undone && w.log.isEmpty)
    }
    @Test func saysWhenItCouldNotGoBack() async {
        #expect(await WindowMove.run(fullScreen: true, in: World(full: true, [.enter(.target), .enter(.source)])) == .stuck)
        #expect(await WindowMove.run(fullScreen: false, in: World([.put(.target), .put(.source)])) == .stuck)
    }
}
