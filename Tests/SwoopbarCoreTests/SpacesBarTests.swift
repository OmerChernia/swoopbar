import Testing
@testable import SwoopbarCore

@Suite struct SpacesBarTests {
    private let display = SpacesBar.Box(x: 0, y: 0, width: 3008, height: 1692)
    /// Ten thumbnails as macOS 27.2 gave them on 26 December 2026.
    private func raw(_ names: [String], shift: Double = 0) -> [SpacesBar.Raw] {
        names.enumerated().map { .init(name: $1, position: .init(x: 1504 + (Double($0) - Double(names.count - 1) / 2) * 192 + shift, y: 77), width: 190, height: 129) }
    }
    private let ten = ["Desktop", "PairB", "PairA", "Mail", "Safari", "x", "y", "z", "Notes", "w"]

    @Test func thePositionIsTheMiddleOnMacOS27() throws {
        let row = try #require(SpacesBar.row(raw(ten), in: display))
        #expect(SpacesBar.middle(row[2].box) == .init(x: 1024, y: 77) && row[2].box.x == 929)
        #expect(SpacesBar.canGrab(row[2].box, in: display))
    }
    @Test func anotherMacOSMayGiveTheCorner() throws {
        let row = try #require(SpacesBar.row(raw(ten, shift: -95), in: display))
        #expect(SpacesBar.middle(row[2].box).x == 1024)
        #expect(SpacesBar.row(raw(ten, shift: 95), in: display) == nil && SpacesBar.row(raw(ten, shift: 40), in: display) == nil && SpacesBar.row([], in: display) == nil)
    }
    @Test func onlyWhatIsInReach() {
        let second = SpacesBar.Box(x: -1920, y: 200, width: 1920, height: 1080)
        #expect(SpacesBar.canGrab(.init(x: -1900, y: 210, width: 190, height: 120), in: second))
        for b in [SpacesBar.Box(x: -1960, y: 210, width: 190, height: 120), .init(x: -100, y: 210, width: 190, height: 120), .init(x: -1000, y: 210, width: 190, height: 30), .init(x: -1000, y: 900, width: 190, height: 120)] {
            #expect(!SpacesBar.canGrab(b, in: second), "\(b)")
        }
    }

    @Test func thePlacesHaveToFitTheNames() {
        let apps = [[], ["PairB"], ["PairA"], ["Mail"], ["Safari"], ["Xcode"], [], [], ["Notes"], []]
        #expect(SpacesBar.doubt(names: ten, apps: apps) == nil)              // "x" is the title of a window, which proves nothing
        #expect(SpacesBar.doubt(names: Array(ten.dropLast()), apps: apps) == "9 thumbnails for 10 Spaces")
        var other = ten; other.swapAt(2, 3)
        #expect(SpacesBar.doubt(names: other, apps: apps) == "another order")
        // Two windows of one app, and a title that names another app.
        #expect(SpacesBar.doubt(names: ["Desktop", "Safari", "Safari", "How to use Safari - Mail"], apps: [[], ["Safari"], ["Safari"], ["Mail"]]) == nil)
    }
    @Test func theDraggedAppComesFromItsSide() {
        #expect(SpacesBar.side(from: 2, to: 1) == .right && SpacesBar.side(from: 1, to: 2) == .left && SpacesBar.side(from: 8, to: 1) == .right)
    }

    @Test func dropsOnlyIfAllOthersAreElsewhere() throws {
        func now(_ n: [String]) throws -> [SpacesBar.Thumbnail] { try #require(SpacesBar.row(raw(n), in: display)) }
        func objection(_ n: [String], a: Int = 2, b: Int = 1, x: Double = 832) throws -> String? { SpacesBar.objection(before: ten, pair: (2, 1), now: try now(n), a: a, b: b, x: x) }
        var joined = ten; joined[1] = "PairB and PairA"
        #expect(try objection(ten) == nil && objection(joined) == nil)
        #expect(try objection(joined, x: 1216) == "another Space was under the pointer" && objection(joined, x: 640) == "another Space was under the pointer")
        #expect(try objection(joined, x: 1024) == "not on the other thumbnail")
        #expect(try objection(Array(ten.dropLast())) == "the row has changed")
        var strange = joined; strange[4] = "?"
        #expect(try objection(strange) == "an unknown thumbnail")
        // Dragged past others: the two have other places now, and the rest closed up.
        let far = ["Desktop", "PairB and Mail", "Mail", "PairA", "Safari"], was = ["Desktop", "PairB", "PairA", "Safari", "Mail"]
        #expect(SpacesBar.objection(before: was, pair: (4, 1), now: try now(far), a: 2, b: 1, x: SpacesBar.middle(try now(far)[1].box).x) == nil)
    }

    @Test func theWay() {
        let a = SpacesBar.Box(x: 900, y: 20, width: 190, height: 129), b = SpacesBar.Box(x: 708, y: 20, width: 190, height: 129), far = SpacesBar.Box(x: 2436, y: 20, width: 190, height: 129)
        let near = SpacesBar.path(from: a, to: b, side: .right), long = SpacesBar.path(from: a, to: far, side: .left)
        #expect(near.first == .init(x: 987, y: 84.5) && near.last == SpacesBar.spot(b, .right) && near.count == 46)
        #expect(long.last == SpacesBar.spot(far, .left) && long.count > near.count && long.count <= 121)
        #expect(zip(near, near.dropFirst()).allSatisfy { $0.x > $1.x } && zip(long, long.dropFirst()).allSatisfy { $0.x < $1.x })
        // Never a jump over a whole thumbnail.
        #expect(zip(long, long.dropFirst()).allSatisfy { $1.x - $0.x < 95 })
        // Also at the quick pace, past seven others and back: under 60 steps of some 18 ms, and it still arrives slowly.
        let quick = SpacesBar.path(from: b, to: .init(x: b.x + 1435, y: 20, width: 190, height: 129), side: .right, steps: 24), moves = zip(quick, quick.dropFirst()).map { abs($1.x - $0.x) }
        #expect(quick.count <= 65 && moves.max()! < 60 && moves.last! < 10)
        // The other half: past it, and back from that side.
        let round = SpacesBar.path(from: a, to: b, side: .left), least = round.map(\.x).min()!
        #expect(round.last == SpacesBar.spot(b, .left) && least < b.x && least > b.x - b.width / 2 && round.last!.x > least)
        #expect(SpacesBar.isNamedFirst("PairA", before: "PairB", in: "PairA and PairB") == true && SpacesBar.isNamedFirst("PairA", before: "PairB", in: "PairB & PairA") == false)
        #expect(SpacesBar.isNamedFirst("PairA", before: "PairB", in: "PairA") == nil && SpacesBar.isNamedFirst("", before: "x", in: "x") == nil)
        #expect(SpacesBar.follow(.init(x: 0, y: 0), to: .init(x: 30, y: 40), limit: 10) == .init(x: 6, y: 8) && SpacesBar.follow(.init(x: 3, y: 4), to: .init(x: 3, y: 4), limit: 10) == .init(x: 3, y: 4))
    }
    /// As seen in a join by hand: dragged past three others, whose order stayed.
    @Test func theOthersKeepTheirOrder() {
        let before = [4, 1197, 1118, 29, 524, 1201, 114], after = [4, 1197, 1118, 29, 524, 114]
        #expect(SpacesBar.othersKept(before, after, except: [1197, 1201]))
        #expect(!SpacesBar.othersKept(before, [4, 1197, 29, 1118, 524, 114], except: [1197, 1201]) && !SpacesBar.othersKept(before, [4, 1197, 1118, 29, 524], except: [1197, 1201]))
    }

    // MARK: To another display

    private let left = SpacesBar.Box(x: -1680, y: -91, width: 1680, height: 1050)
    private func isOn(_ p: SpacesBar.Point, _ d: SpacesBar.Box) -> Bool { p.x >= d.x && p.x < d.x + d.width && p.y >= d.y && p.y < d.y + d.height }
    @Test func theWayNeverLeavesTheDisplays() throws {
        let above = SpacesBar.Box(x: 600, y: -1080, width: 1920, height: 1080)
        for (a, b) in [(display, left), (left, display), (display, above), (above, display)] {
            for from in [0.05, 0.5, 0.95] { for to in [0.05, 0.5, 0.95] {
                let p = SpacesBar.Point(x: a.x + a.width * from, y: a.y + 70), q = SpacesBar.Point(x: b.x + b.width * to, y: b.y + 60)
                let way = try #require(SpacesBar.way(from: p, on: a, to: q, on: b))
                #expect(way.last == q && way.allSatisfy { isOn($0, a) || isOn($0, b) } && way.count < 35)
            } }
        }
        #expect(SpacesBar.way(from: .init(x: 10, y: 10), on: display, to: .init(x: 5000, y: 10), on: .init(x: 4000, y: 0, width: 1920, height: 1080)) == nil)
    }
    @Test func itLandsBesideTheRowAndNeverOnAThumbnail() throws {
        let row = try #require(SpacesBar.row(raw(ten), in: display)), p = try #require(SpacesBar.landing(row, in: display))
        #expect(!row.contains { $0.box.covers(x: p.x, margin: 12) } && p.x < display.width - 100 && p.y == 77)
        let full = SpacesBar.Thumbnail(name: "x", box: .init(x: 2700, y: 10, width: 190, height: 129))
        #expect(SpacesBar.landing([full], in: display) == nil && SpacesBar.landing([], in: display) == nil)
    }
    @Test func onlyTheDraggedOneMayComeToTheOtherBar() throws {
        let was = ["Desktop", "Mail", "Mail"]
        func now(_ n: [String]) -> [SpacesBar.Thumbnail] { n.enumerated().map { .init(name: $1, box: .init(x: Double($0) * 200, y: 10, width: 190, height: 129)) } }
        #expect(SpacesBar.residents(was, in: now(was))?.count == 3)
        #expect(try #require(SpacesBar.residents(was, in: now(was + ["PairA"]))).last?.box.x == 400)
        #expect(SpacesBar.residents(was, in: now(["Desktop", "PairA", "Mail", "Mail"]))?.map(\.box.x) == [0, 400, 600])
        for bad in [["Desktop", "Mail"], ["Desktop", "Mail", "Mail and PairA"], ["Mail", "Desktop", "Mail"], was + ["a", "b"]] { #expect(SpacesBar.residents(was, in: now(bad)) == nil) }
    }
}
