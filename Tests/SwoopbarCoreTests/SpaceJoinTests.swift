import CoreGraphics
import Testing
@testable import SwoopbarCore

@Suite struct SpaceJoinTests {
    private func tile(_ window: Int, _ x: Double, _ width: Double, in space: Int = 10, least: Double = 0) -> SpaceTile {
        SpaceTile(space: space, id: window + 100, window: window, x: x, width: width, height: 1692, minWidth: least)
    }
    private func display(_ id: String, _ current: Int?, _ spaces: [Space]) -> DisplaySpaces { DisplaySpaces(display: id, current: current, spaces: spaces) }

    @Test func theTilesAreRead() {
        let raw: [[String: Any]] = [["Spaces": [
            ["id64": 4, "type": 0],
            ["id64": 10, "type": 4, "TileLayoutManager": ["TileSpaces": [
                ["id64": 12, "TileWindowID": 7, "TileRect": ["X": 0, "Y": 0, "Width": 1498, "Height": 1692], "SizeConstraints": ["Min": ["Width": 600]]],
                ["id64": 13, "TileWindowID": 8], ["id64": 14]]]]]]]
        let t = SpaceTile.parse(raw)
        #expect(t.count == 2 && t[0] == SpaceTile(space: 10, id: 12, window: 7, x: 0, width: 1498, height: 1692, minWidth: 600))
        #expect(t[1].width == 0 && SpaceTile.parse([]).isEmpty && SpaceTile.parse([["Spaces": 3]]).isEmpty)
    }
    @Test func bothAndNothingElse() {
        let right = [tile(1, 1510, 1498), tile(2, 0, 1498)]
        #expect(SpaceJoin.pair(1, 2, in: 10, right)?.map(\.window) == [2, 1])
        #expect(SpaceJoin.pair(1, 2, in: 11, right) == nil && SpaceJoin.pair(1, 3, in: 10, right) == nil)
        #expect(SpaceJoin.pair(1, 2, in: 10, [tile(1, 0, 3008, in: 9), tile(2, 0, 3008)]) == nil)
        // In both Spaces for a moment.
        #expect(SpaceJoin.pair(1, 2, in: 10, right + [tile(1, 0, 3008, in: 9)]) == nil)
        #expect(SpaceJoin.pair(1, 2, in: 10, right + [tile(3, 0, 5)]) == nil)
    }
    @Test func theSideCountsOnlyOnceTheyShare() {
        let p = [tile(2, 0, 1498), tile(1, 1510, 1498)]
        #expect(SpaceJoin.side(of: 1, p) == .right && SpaceJoin.side(of: 2, p) == .left && SpaceJoin.side(of: 3, p) == nil)
        #expect(SpaceJoin.side(of: 1, [tile(2, 0, 3008), tile(1, 1510, 1498)]) == nil, "one still has the whole width")
        #expect(SpaceJoin.side(of: 1, [tile(2, 0, 3008), tile(1, 0, 3008)]) == nil && SpaceJoin.side(of: 1, []) == nil)
        #expect(SpaceJoin.side(of: 1, [tile(2, -1680, 834), tile(1, -834, 834)]) == .right, "a display to the left")
    }
    @Test func halvesAsSeen() {
        #expect(SpaceJoin.halves([tile(1, 0, 1498), tile(2, 1510, 1498)]) == .even)
        // 28 December 2026, 23:10.
        let odd = [tile(1, 0, 2469), tile(2, 2481, 527)]
        #expect(SpaceJoin.halves(odd) == .uneven && SpaceJoin.half(odd) == 1498)
        #expect(SpaceJoin.halves([tile(1, 0, 1000, least: 1000), tile(2, 1012, 668)]) == .forced)
        #expect(SpaceJoin.halves([tile(1, 0, 668), tile(2, 680, 1000, least: 990)]) == .forced)
        #expect(SpaceJoin.halves([tile(1, 0, 1300, least: 1000), tile(2, 1312, 368)]) == .uneven, "it could be narrower")
        #expect(SpaceJoin.halves([tile(1, 0, 2469, least: 740), tile(2, 2481, 527)]) == .uneven && SpaceJoin.halves([]) == .uneven)
    }
    @Test func bothWindowsFollowTheirTiles() {
        func frame(_ x: Double, _ width: Double) -> CGRect { CGRect(x: x, y: 30, width: width, height: 1662) }
        let p = [tile(2, 0, 1498), tile(1, 1510, 1498)]
        #expect(SpaceJoin.follow(p, [frame(0, 1498), frame(1510, 1498)]) && SpaceJoin.follow(p, [frame(0, 1490), frame(1515, 1488)]))
        // 29 December 2026: the tiles were even, one window was not. It covered the other, or left a gap.
        #expect(!SpaceJoin.follow(p, [frame(0, 2469), frame(1510, 1498)]) && !SpaceJoin.follow(p, [frame(0, 940), frame(1510, 1498)]))
        #expect(!SpaceJoin.follow(p, [frame(0, 1498)]) && !SpaceJoin.follow([], []) && !SpaceJoin.follow(p, [frame(0, 1498), frame(2068, 940)]))
        #expect(SpaceJoin.follow([tile(2, -1680, 837), tile(1, -831, 831)], [frame(-1680, 837), frame(-831, 831)]))
    }
    @Test func onlyAnEmptySpaceOutOfViewMayGo() {
        let full = Space(id: 9, kind: .fullScreen, pids: []), desk = Space(id: 4, kind: .desktop, pids: []), pair = Space(id: 10, kind: .fullScreen, pids: [5], windows: [.init(id: 1, pid: 5)])
        let good = [display("A", 10, [desk, full, pair]), display("B", 20, [Space(id: 20, kind: .desktop, pids: [])])], tiles = [tile(1, 0, 3008)]
        #expect(SpaceJoin.canRemove(9, good, tiles))
        #expect(!SpaceJoin.canRemove(4, good, tiles), "a desktop")
        #expect(!SpaceJoin.canRemove(10, [display("A", 4, [desk, pair])], tiles), "it holds a window")
        #expect(!SpaceJoin.canRemove(9, good, tiles + [tile(3, 0, 3008, in: 9)]), "it holds a tile")
        #expect(!SpaceJoin.canRemove(9, [display("A", 9, [desk, full, pair])], tiles), "it shows")
        #expect(!SpaceJoin.canRemove(9, [display("A", nil, [desk, full, pair])], tiles), "not known what shows")
        #expect(!SpaceJoin.canRemove(8, good, tiles) && !SpaceJoin.canRemove(9, [display("A", 10, [full, pair]), display("B", 4, [desk, full])], tiles))
    }
}
