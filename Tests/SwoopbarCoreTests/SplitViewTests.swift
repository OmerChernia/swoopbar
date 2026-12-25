import Testing
@testable import SwoopbarCore

@Suite struct SplitViewTests {
    private let names: [Int32: String] = [1: "a", 2: "b", 3: "c", 11: "a"]
    private func space(_ id: Int, _ pids: Int32..., kind: Space.Kind = .fullScreen) -> Space {
        Space(id: id, kind: kind, pids: pids, windows: pids.enumerated().map { SpaceWindow(id: id * 10 + $0, pid: $1) })
    }
    private func places(_ s: Space...) -> [FullScreenPlace] { s.compactMap { FullScreenPlace($0) { names[$0] } } }
    private let ab = TileID.of(["a", "b"])!

    // MARK: Grouping
    @Test func twoAppsShareOneTile() {
        #expect(ab == TileID.of(["b", "a"]) && TileID.isPair(ab) && TileID.apps(ab) == ["a", "b"])
        #expect(TileID.of(["a"]) == "a" && TileID.of([]) == nil && TileID.apps("a") == ["a"] && !TileID.isPair("a"))
        #expect(TileID.apps(TileID.of(["com.x.b", "com.x.a"])!) == ["com.x.a", "com.x.b"])
    }
    @Test func twoWindowsOfOneAppAreItsOwnTile() {
        let p = places(space(5, 1, 1))
        #expect(p[0].tile == "a" && p[0].apps.count == 2)
    }
    @Test func aPairKeepsTheSidesOfItsWindows() {
        let p = places(space(5, 2, 1))[0]
        #expect(p.tile == ab && p.apps.map(\.id) == ["b", "a"] && p.apps.map { $0.window?.id } == [50, 51])
    }
    @Test func sameAppAlsoOnItsOwn() {
        let p = places(space(1, 1, kind: .desktop), space(5, 1, 2), space(6, 1), space(7, 1))
        #expect(p.map(\.tile) == [ab, "a", "a"] && FullScreenPlace.tiles(p) == [ab, "a"])
        #expect(p.filter { $0.tile == "a" }.map(\.space) == [6, 7])       // its own tile never leads to the pair
    }
    @Test func desktopsAndUnknownAppsAreNoTiles() {
        #expect(places(space(1, 1, kind: .desktop), space(2, 99), space(3)).isEmpty)
        #expect(places(space(4, 1, 99)).map(\.tile) == ["a"])
        let withoutWindows = FullScreenPlace(Space(id: 8, kind: .fullScreen, pids: [1])) { names[$0] }
        #expect(withoutWindows?.tile == "a" && withoutWindows?.apps.first?.window == nil)
    }
    @Test func theCurrentTileIsThePair() {
        let tiles = [AppID.desktop, "a", ab].map(Tile.init)
        #expect(StartTile.index(tiles: tiles, currentKind: .fullScreen, currentTile: ab, frontmost: "a") == 2)
    }

    // MARK: Order
    @Test func aNewPairStartsWhereItsFirstAppWas() {
        var o = TileOrder(saved: [AppID.desktop, "x", "b", "y", "a"])
        let new = o.learn([ab, "x", "y"])
        #expect(new && o.saved == [AppID.desktop, "x", "b", ab, "y", "a"])
        #expect(o.tiles(fullScreen: ["y", ab, "x"]).map(\.id) == [AppID.desktop, "x", ab, "y"])
        let changed = o.learn(["a", "b", "x", "y"]); #expect(!changed)                          // split again: both are back in their places
        #expect(o.tiles(fullScreen: ["a", "b", "x", "y"]).map(\.id) == [AppID.desktop, "x", "b", "y", "a"])
    }
    @Test func anAppFirstSeenInAPairStaysNextToIt() {
        var o = TileOrder(saved: [AppID.desktop, "x"])
        let pair = o.learn([ab, "y"])
        #expect(pair && o.saved == [AppID.desktop, "x", ab, "y"])
        let single = o.learn(["b"])
        #expect(single && o.saved == [AppID.desktop, "x", ab, "b", "y"])
    }
    @Test func theAppsOfAMovedPairComeAlong() {
        var o = TileOrder(saved: [AppID.desktop, "a", ab, "x", "b", "y"])
        o.reorder(visible: [AppID.desktop, "x", "y", ab])
        #expect(o.tiles(fullScreen: ["x", "y", ab]).map(\.id) == [AppID.desktop, "x", "y", ab])
        #expect(o.tiles(fullScreen: ["a", "b", "x", "y"]).map(\.id) == [AppID.desktop, "x", "y", "a", "b"])
    }
    @Test func aVisibleAppOfAMovedPairStays() {
        var o = TileOrder(saved: [AppID.desktop, "a", ab, "x"])
        o.reorder(visible: [AppID.desktop, "a", "x", ab])
        #expect(o.saved == [AppID.desktop, "a", "x", ab])
    }

    // MARK: Jump
    @Test func theLastUsedAppGetsTheKeyboard() {
        let all = places(space(5, 1, 2), space(6, 3))
        var f = SplitFocus()
        #expect(f.app(in: all[0])?.id == "a")                             // not known: the left one
        f.note("b", shown: [5], all: all); #expect(f.app(in: all[0])?.window?.id == 51)
        f.note("c", shown: [6], all: all); f.note("a", shown: [6], all: all)   // the pair is not on the screen
        f.note("x", shown: [5], all: all); #expect(f.app(in: all[0])?.id == "b")
        f.note("c", shown: [6], all: [all[1]]); #expect(f.app(in: all[0])?.id == "a")       // that Space was gone
    }
    @Test func withoutThePermissionAnAppThatIsOnlyThereIsAsked() {
        let all = places(space(5, 1, 2), space(6, 1))
        var f = SplitFocus()
        #expect(f.appToActivate(in: all[0], all: all)?.id == "b")
        f.note("a", shown: [5], all: all); #expect(f.appToActivate(in: all[0], all: all)?.id == "b")
        let both = all + places(space(7, 2)); #expect(f.appToActivate(in: both[0], all: both)?.id == "a")
    }

    // MARK: Desktop
    @Test func desktopIcons() {
        func w(_ id: Int, _ app: String, _ visible: Bool = true) -> DesktopWindow { DesktopWindow(id: id, pid: 1, bundleID: app, isVisible: visible) }
        #expect(DesktopIcons.apps([w(1, "a"), w(2, "b", false), w(3, "a"), w(4, "c")]) == ["a", "c"])
        #expect(DesktopIcons.choose(["a", "b", "c", "d"]) == (["a", "b", "c", "d"], 0))
        #expect(DesktopIcons.choose(["a", "b", "c", "d", "e"]) == (["a", "b", "c"], 2) && DesktopIcons.choose([]) == ([], 0))
    }
}
