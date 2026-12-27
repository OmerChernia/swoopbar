import Testing
@testable import SwoopbarCore

/// Two windows and what macOS does with them, with one thing that goes wrong.
@MainActor private final class World: PairWorld {
    enum Place: Equatable { case desktop, own, half, pair }
    enum Fault: Hashable { case leave(Int), leaveOnce(Int), enter(Int), enterOnce(Int), staysHalf }
    var place: [Int: Place], faults: Set<Fault>, log: [String] = [], stopAfter: String?, isStopped = false
    init(_ both: Place, _ faults: Set<Fault> = []) { place = [1: both, 2: both]; self.faults = faults }
    private func note(_ s: String) { log.append(s); if s == stopAfter { isStopped = true } }
    private func fails(_ always: Fault, _ once: Fault) -> Bool { faults.contains(always) || faults.remove(once) != nil }
    func isFullScreen(_ w: PairWindow) -> Bool { place[w.id] != .desktop }
    func fillsScreen(_ w: PairWindow) -> Bool { place[w.id] == .own }
    func together(_ a: PairWindow, _ b: PairWindow) -> Int? { place[1] == .pair && place[2] == .pair ? 7 : nil }
    func leave(_ w: PairWindow) async -> Bool {
        note("leave \(w.id)")
        if fails(.leave(w.id), .leaveOnce(w.id)) { return false }
        let other = 3 - w.id
        if place[other] == .pair { place[other] = faults.contains(.staysHalf) ? .half : .own }       // what stays behind
        place[w.id] = .desktop; return true
    }
    func enter(_ w: PairWindow) async -> Bool {
        note("enter \(w.id)")
        if fails(.enter(w.id), .enterOnce(w.id)) { return false }
        place[w.id] = .own; return true
    }
}

@MainActor @Suite struct PairMakerTests {
    private let one = PairWindow(id: 1, pid: 1), two = PairWindow(id: 2, pid: 2)

    @Test func splitEndsWithTwoFullScreens() async {
        for faults: Set<World.Fault> in [[], [.staysHalf], [.enterOnce(1)], [.staysHalf, .enterOnce(2)]] {
            let w = World(.pair, faults)
            #expect(await PairMaker.split(one, two, in: w) == .done && w.place == [1: .own, 2: .own], "\(faults)")
        }
    }
    @Test func neverStopsHalfWay() async {
        let s = World(.pair); s.stopAfter = "leave 1"
        #expect(await PairMaker.split(one, two, in: s) == .done && s.place == [1: .own, 2: .own])
        let early = World(.pair); early.isStopped = true
        #expect(await PairMaker.split(one, two, in: early) == .undone && early.log.isEmpty)
    }
    @Test func splitThatFails() async {
        let w = World(.pair, [.leave(1)])
        #expect(await PairMaker.split(one, two, in: w) == .undone && w.place == [1: .pair, 2: .pair])
        #expect(await PairMaker.split(one, two, in: World(.pair, [.enter(1)])) == .stuck)
        #expect(await PairMaker.split(one, two, in: World(.own)) == .refused)
        #expect(await PairMaker.split(one, one, in: World(.pair)) == .refused)
    }

    // Three tiles of 100 with gaps of 10: -160...-60, -50...50, 60...160.
    @Test func aim() {
        func at(_ x: Double) -> Int? { JoinAim.target(x: x, count: 3, tile: 100, gap: 10) }
        #expect(at(-135) == 0 && at(-90) == 0 && at(-5) == 1 && at(30) == 1 && at(120) == 2)
        #expect([-155, -65, -55, 45, 55, 65, 155, 400, -400].allSatisfy { at($0) == nil })       // edges and gaps keep reordering
        #expect(JoinAim.target(x: 0, count: 0, tile: 100, gap: 10) == nil)
    }
    @Test func aTileThatCanBeJoinedStaysUntilItIsPassed() {
        func to(_ x: Double, from: Int, joins: Bool) -> Int { JoinAim.landing(x: x, from: from, count: 3, tile: 100, gap: 10) { _ in joins } }
        // To the right over the middle one, then to the left.
        #expect([-45, 0, 30].allSatisfy { to($0, from: 0, joins: true) == 0 } && to(33, from: 0, joins: true) == 1 && to(100, from: 0, joins: true) == 1 && to(145, from: 0, joins: true) == 2)
        #expect([45, 0, -30].allSatisfy { to($0, from: 2, joins: true) == 2 } && to(-33, from: 2, joins: true) == 1 && to(-145, from: 2, joins: true) == 0)
        // One that cannot be joined makes room at its middle, as ever.
        #expect(to(-1, from: 0, joins: false) == 0 && to(0, from: 0, joins: false) == 1 && to(0, from: 2, joins: false) == 1 && to(1, from: 2, joins: false) == 2)
        #expect(to(0, from: 1, joins: true) == 1 && to(900, from: 1, joins: true) == 2 && to(-900, from: 1, joins: true) == 0)
    }
    /// Wherever a mark can appear, the tile under it has not moved.
    @Test func theTargetNeverMovesAway() {
        for from in 0..<6 { for step in -400...400 {
            let x = Double(step)
            guard let i = JoinAim.target(x: x, count: 6, tile: 100, gap: 10), i != from else { continue }
            let to = JoinAim.landing(x: x, from: from, count: 6, tile: 100, gap: 10) { _ in true }
            #expect(from < i ? to < i : to > i, "from \(from) at \(step)")
        } }
    }
    // Three tiles as above. With a gap at 1 the row is -215...215, and the tiles are in slots 0, 2 and 3.
    @Test func aTileFromBelowOpensAGapOnlyAtAnEdge() {
        func at(_ x: Double, _ open: Int?, joins: Bool = true) -> [Int?] { let r = JoinAim.gap(x: x, count: 3, tile: 100, gap: 10, open: open) { _ in joins }; return [r.gap, r.target] }
        #expect(at(0, nil) == [nil, 1] && at(-110, nil) == [nil, 0] && at(-55, nil) == [1, nil] && at(-45, nil) == [1, nil] && at(45, nil) == [2, nil])
        #expect(at(-55, 1) == [1, nil] && at(55, 1) == [1, 1] && at(165, 1) == [1, 2] && at(-165, 1) == [1, 0])
        #expect(at(-500, nil) == [0, nil] && at(500, 1) == [3, nil])
        // One that cannot be joined makes room at its middle.
        #expect(at(-1, nil, joins: false) == [1, nil] && at(1, nil, joins: false) == [2, nil])
    }
    /// After the row has moved, the same point asks for the same thing: nothing runs away from a hand that rests.
    @Test func theRowComesToRest() {
        for joins in [true, false] { for open in [nil, 0, 1, 2, 3, 4, 5] as [Int?] { for x in -400...400 {
            func next(_ g: Int?) -> (gap: Int?, target: Int?) { JoinAim.gap(x: Double(x), count: 5, tile: 100, gap: 10, open: g) { _ in joins } }
            let one = next(open), two = next(one.gap), three = next(two.gap)
            #expect(two.gap == three.gap && two.target == three.target, "\(joins) \(String(describing: open)) \(x)")
        } } }
    }
    @Test func theHalfUnderThePointer() {
        func side(_ x: Double, _ last: PairSide? = nil) -> PairSide { JoinAim.side(x: x, tile: 1, slots: 3, tile: 100, gap: 10, last: last) }
        #expect(side(-20) == .left && side(20) == .right && side(3, .left) == .left && side(-3, .right) == .right && side(8, .left) == .right)
    }
    @Test func whoMayJoin() {
        let pair = TileID.of(["a", "b"])!
        #expect(JoinAim.canJoin("a", "b") && !JoinAim.canJoin("a", "a") && !JoinAim.canJoin("c", pair) && !JoinAim.canJoin(pair, "c"))
        #expect(!JoinAim.canJoin("a", AppID.desktop) && !JoinAim.canJoin(AppID.desktop, "a"))
    }
    @Test func aPairTakesThePlaceItWasDroppedOn() {
        var o = TileOrder(saved: [AppID.desktop, "a", "x", "b"]); let pair = TileID.of(["a", "b"])!
        o.placePair(pair, at: "b")
        #expect(o.tiles(fullScreen: ["x", pair]).map(\.id) == [AppID.desktop, "x", pair])
        o.placePair(pair, at: "a")
        #expect(o.saved == [AppID.desktop, pair, "a", "x", "b"])
    }
}
