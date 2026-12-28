import CoreGraphics
import Testing
@testable import SwoopbarCore

@Suite struct SpaceMoveTests {
    private func display(_ id: String, _ current: Int?, _ spaces: [Int]) -> DisplaySpaces {
        DisplaySpaces(display: id, current: current, spaces: spaces.map { Space(id: $0, kind: .fullScreen, pids: []) })
    }
    @Test func itGoesBesideItsNeighbour() {
        #expect(SpaceMove.index(after: 7, before: 8, in: [1, 7, 8]) == 2)
        #expect(SpaceMove.index(after: nil, before: 7, in: [1, 7, 8]) == 1)
        #expect(SpaceMove.index(after: 99, before: 98, in: [1, 7, 8]) == 3 && SpaceMove.index(after: nil, before: nil, in: []) == 0)
        #expect(SpaceMove.index(after: 99, before: 8, in: [1, 7, 8]) == 2)
    }
    @Test func onlyTheListsProveIt() {
        let before = [display("A", 1, [1, 2, 3]), display("B", 9, [9])]
        #expect(!SpaceMove.isThere(2, on: "B", in: before))
        #expect(SpaceMove.isThere(2, on: "B", in: [display("A", 1, [1, 3]), display("B", 9, [9, 2])]))
        // In both lists for a moment, or in none.
        #expect(!SpaceMove.isThere(2, on: "B", in: [display("A", 1, [1, 2, 3]), display("B", 9, [9, 2])]) && !SpaceMove.isThere(2, on: "B", in: [display("A", 1, [1, 3]), display("B", 9, [9])]))
    }
    @Test func theOthersStayInOrder() {
        let before = [display("A", 2, [1, 2, 3]), display("B", 9, [9, 8])]
        #expect(SpaceMove.othersKept(before, [display("A", 1, [1, 3]), display("B", 9, [9, 2, 8])], except: [2]))
        #expect(!SpaceMove.othersKept(before, [display("A", 1, [3, 1]), display("B", 9, [9, 2, 8])], except: [2]))
        #expect(!SpaceMove.othersKept(before, [display("A", 1, [1]), display("B", 9, [9, 2, 8])], except: [2]))
        #expect(!SpaceMove.othersKept(before, [display("A", 2, [1, 3]), display("B", 9, [9, 2, 8])], except: [2]), "shows a Space that it no longer has")
    }
    @Test func theWindowsGetTheNewSize() {
        let big = CGRect(x: 0, y: 0, width: 3008, height: 1692), small = CGRect(x: -1680, y: -91, width: 1680, height: 1050)
        #expect(SpaceMove.fits([big], on: big, [small], on: small) && SpaceMove.fits([small], on: small, [big], on: big))
        #expect(!SpaceMove.fits([big], on: big, [CGRect(x: -1680, y: -91, width: 3008, height: 1692)], on: small))
        #expect(!SpaceMove.fits([small], on: small, [CGRect(x: 0, y: 0, width: 1680, height: 1050)], on: big))
        // A pair with its divider, and a window that never filled its display.
        let l = CGRect(x: -1680, y: -91, width: 834, height: 1050), r = CGRect(x: -834, y: -91, width: 834, height: 1050)
        let halves = [CGRect(x: 0, y: 0, width: 1498, height: 1692), CGRect(x: 1510, y: 0, width: 1498, height: 1692)]
        #expect(SpaceMove.fits(halves, on: big, [l, r], on: small) && !SpaceMove.fits(halves, on: big, [l, l], on: small.offsetBy(dx: 900, dy: 0)))
        #expect(SpaceMove.fits([CGRect(x: 500, y: 0, width: 800, height: 900)], on: big, [CGRect(x: -1300, y: -91, width: 800, height: 900)], on: small))
        #expect(!SpaceMove.fits([big], on: big, [], on: small))
    }
}
