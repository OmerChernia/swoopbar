import Foundation
import CDockSwipe
import CoreGraphics
import Testing
@testable import SwoopbarCore

private func hex(_ s: String) -> [UInt8] {
    let b = s.split(separator: " ").map { UInt8($0, radix: 16)! }
    return b + [UInt8](repeating: 0, count: 18 - b.count)
}

@Suite struct ThumbMouseTests {
    private typealias C = ThumbMouse.Candidate
    @Test func knownMice() {
        #expect(C(name: "MX Master 3S").model == .mxMaster && C(name: "M720 Triathlon").model == .m720)
        #expect(C(name: "Desk", productID: 0xB015, isMouse: true).model == .m720)      // renamed by its owner
        #expect(C(name: "Desk", productID: 0xB034, isMouse: true).model == .mxMaster)
        #expect(C(name: "MX Master 2S", productID: 0xB019, isMouse: true).model == .mxMaster)
    }
    @Test func aKnownIDIsEnough() {
        #expect(C(name: "M720 Triathlon", productID: 0xB015, isMouse: false).model == .m720)      // lists a keyboard first
        #expect(C(name: "Desk", productID: 0xB034, isMouse: false).model == .mxMaster)
        #expect(C(name: "M720", productID: 0xB35B, isMouse: false).model == nil && C(name: "MX Master", isMouse: false).model == nil)
    }
    @Test func otherDevicesAreNeverChosen() {
        let others = [C(name: "MX Keys", productID: 0xB35B, isMouse: false), C(name: "M720", productID: 0xB35B, isMouse: false),
                      C(name: "MX Anywhere 3", productID: 0xB025, isMouse: true), C(name: "")]
        #expect(others.allSatisfy { $0.model == nil } && ThumbMouse.choose(others) == nil && ThumbMouse.choose([]) == nil)
        let c = ThumbMouse.choose(others + [C(name: "M720 Triathlon")])
        #expect(c?.index == 4 && c?.model == .m720)
    }
    @Test func mxMasterGoesFirst() {
        let c = ThumbMouse.choose([C(name: "M720 Triathlon"), C(name: "MX Master 3S")])
        #expect(c?.index == 1 && c?.model == .mxMaster)
    }
}

@Suite struct ParserTests {
    @Test func m720StreamActsLikeAnMXMaster() {
        func events(_ text: String) -> [InputEvent] {
            var p = ThumbPacketParser(), all: [InputEvent] = []
            for line in text.split(separator: "\n") {
                let part = line.split(separator: " ", maxSplits: 1)
                all += p.parse(hex(String(part[1])), at: TimeInterval(part[0])!)
            }
            return all
        }
        let m720 = packetStream.replacingOccurrences(of: "00 c3", with: "00 d0").split(separator: "\n")
            .map { $0.replacingOccurrences(of: " 09", with: " 0b", range: $0.range(of: " 09")) }.joined(separator: "\n")
        #expect(m720.contains("00 d0") && !m720.contains("c3"))
        #expect(events(packetStream).contains(.press) && events(m720) == events(packetStream))
    }
    @Test func theButtonThatStartedTheHoldEndsIt() {
        var p = ThumbPacketParser()
        #expect(p.parse(hex("0b 00 00 d0"), at: 0) == [.press])
        #expect(p.heldThumb == 0xD0)
        #expect(p.parse(hex("0b 20 00 c3 01"), at: 0.01) == [])            // arms nothing: not this button
        #expect(p.parse(hex("0b 10 00 05"), at: 0.02) == [])
        #expect(p.parse(hex("0b 20 00 d0 01"), at: 0.03) == [])
        #expect(p.parse(hex("0b 10 00 05 ff ff"), at: 0.04) == [.move(dx: 5, dy: -1)])
        #expect(p.parse(hex("0b 00 00 d0 00 56"), at: 0.1) == [])          // the forward button goes down too
        #expect(p.parse(hex("0b 20 00 56"), at: 0.15) == [])
        #expect(p.parse(hex("0b 00 00 56"), at: 0.2) == [.release])
        #expect(p.parse(hex("0b 00 00 00"), at: 0.3) == [])
        #expect(p.parse(hex("0b 2d 00 d0"), at: 0.4) == [] && p.parse(hex("0b 00 00 d0 00 00 07"), at: 0.5) == [])
    }
    @Test func unknownButtonsAreNoted() {
        var p = ThumbPacketParser()
        #expect(p.parse(hex("0b 00 01 a0"), at: 0) == [] && p.parse(hex("0b 00 01 a0"), at: 1) == [])
        #expect(p.unknownControls == [0x1A0])
        _ = p.parse(hex("07 00 5a 04"), at: 2)                             // out of range: another feature
        _ = p.parse(hex("0b 00 00 c3"), at: 3); _ = p.parse(hex("0b 00 00 00"), at: 3.1)
        _ = p.parse(hex("08 00 00 9c"), at: 4)                             // the feature is known by now
        #expect(p.unknownControls == [0x1A0])
        for id in ["60", "61", "62"] { _ = p.parse(hex("0b 00 00 \(id)"), at: 5) }
        #expect(p.unknownControls == [0x1A0, 0x60, 0x61])
        p.reset()
        #expect(p.unknownControls.isEmpty)
    }
    @Test func realClickIgnoresStaleJump() {
        var p = ThumbPacketParser()
        #expect(p.parse(hex("09 20 00 50 01"), at: 0) == [])
        #expect(p.parse(hex("09 20 00 50 00"), at: 0.1) == [])
        #expect(p.featureIndex == nil)
        #expect(p.parse(hex("09 00 00 c3"), at: 1.012) == [.press])
        #expect(p.featureIndex == 9)
        #expect(p.parse(hex("09 10 fe 70 fd fd"), at: 1.021) == [])
        #expect(p.parse(hex("09 20 00 c3 01"), at: 1.028) == [])
        #expect(p.parse(hex("09 00 00 00"), at: 1.156) == [.release])
        #expect(p.parse(hex("09 20 00 c3 00"), at: 1.163) == [])
        #expect(!p.isHeld)
    }
    @Test func realMovement() {
        var p = ThumbPacketParser()
        _ = p.parse(hex("09 00 00 c3"), at: 0)
        _ = p.parse(hex("09 20 00 c3 01"), at: 0.008)
        #expect(p.parse(hex("09 10 00 0b ff ff"), at: 0.02) == [.move(dx: 11, dy: -1)])
        #expect(p.parse(hex("09 10 ff fd 00 00"), at: 0.03) == [.move(dx: -3, dy: 0)])
    }
    @Test func movementFallbackWithoutArmPacket() {
        var p = ThumbPacketParser()
        _ = p.parse(hex("09 00 00 c3"), at: 0)
        #expect(p.parse(hex("09 10 ff ac 00 05"), at: 0.008) == [])
        #expect(p.parse(hex("09 10 00 02"), at: 0.07) == [.move(dx: 2, dy: 0)])
    }
    @Test func repliesToOptionsAreIgnored() {
        var p = ThumbPacketParser()
        #expect(p.parse(hex("09 2d 00 c3"), at: 0) == [])
        #expect(p.parse(hex("09 0d 00 c3"), at: 0) == [])
        #expect(p.parse(hex("09 3d 00 50"), at: 0) == [])
        #expect(p.featureIndex == nil)
    }
    @Test func otherControlsAndFeatures() {
        var p = ThumbPacketParser()
        #expect(p.parse(hex("09 00 00 c4"), at: 0) == [])
        #expect(p.parse(hex("09 10 00 05"), at: 0) == [])      // movement without a hold
        #expect(p.parse(hex("09 00 00 c4 00 c3"), at: 1) == [.press])
        #expect(p.parse(hex("08 00 00 00"), at: 1.1) == [])    // another feature
        #expect(p.parse(hex("09 00 00 c3"), at: 1.2) == [])    // only the other control was let go
        #expect(p.parse(hex("09 00 00 00"), at: 1.3) == [.release])
    }
    @Test func learnsAnyIndexAndRejectsLookalikes() {
        var p = ThumbPacketParser()
        #expect(p.parse(hex("05 00 00 c3 00 00 07"), at: 0) == [])
        #expect(p.parse(hex("0b 00 00 c3"), at: 0) == [.press])
        #expect(p.featureIndex == 0x0b)
    }
    @Test func lostRelease() {
        var p = ThumbPacketParser()
        _ = p.parse(hex("09 00 00 c3"), at: 0)
        #expect(p.parse(hex("09 00 00 c3"), at: 5) == [.cancelled, .press])
        #expect(p.parse(hex("09 20 00 c3 00"), at: 6) == [.release])
    }
    @Test func resetAndShortPackets() {
        var p = ThumbPacketParser()
        #expect(p.parse([], at: 0) == [])
        #expect(p.parse([9, 0, 0, 0xc3], at: 0) == [])
        _ = p.parse(hex("09 00 00 c3"), at: 0)
        let first = p.reset(), second = p.reset()
        #expect(first && !second)
        #expect(p.featureIndex == nil)
    }
}

@Suite struct SelectionTests {
    private func index(_ dx: Int..., count: Int = 9, start: Int = 4, units: Double = 70) -> Int {
        var s = StripSelection(count: count, start: start, units: units)
        dx.forEach { s.move(dx: $0) }
        return s.index
    }
    @Test func thresholds() {
        #expect(index() == 4)
        #expect(index(19) == 4)
        #expect(index(20) == 5)
        #expect(index(-20) == 3)
        #expect(index(139) == 5)
        #expect(index(140) == 6)
        #expect(index(-210) == 1)
        #expect(index(140, -125) == 4)
    }
    @Test func clampsAndTurnsBackAtOnce() {
        #expect(index(5000) == 8)
        #expect(index(-5000) == 0)
        #expect(index(5000, -36) == 7)
        #expect(index(5000, -10) == 8)
        #expect(index(300, count: 1, start: 0) == 0)
        #expect(index(0, count: 0, start: 7) == 0)
    }
    @Test func sensitivity() {
        #expect(StripSelection.unitsPerApp(sensitivity: 4) == 70)
        #expect(StripSelection.unitsPerApp(sensitivity: 1) == 100)
        #expect(StripSelection.unitsPerApp(sensitivity: 9) == 20)
        #expect(StripSelection.unitsPerApp(sensitivity: 99) == 20)
        #expect(index(20, units: 20) == 5)
        #expect(index(40, units: 20) == 6)
    }
}

@Suite struct HoldTests {
    private func session(start: Int = 4) -> HoldSession { HoldSession(count: 9, start: start, units: 70, at: 10) }
    @Test func outcomes() {
        var s = session()
        #expect(s.release(at: 10.14) == .click)
        #expect(s.release(at: 10.5) == .stay)
        s.move(dx: 5)
        #expect(s.release(at: 10.2) == .click)
        s.move(dx: 30)
        #expect(s.release(at: 10.2) == .jump(5))
        #expect(s.release(at: 10.6) == .jump(5))
        s.move(dx: -35)
        #expect(s.release(at: 10.2) == .stay)     // moved and came back is not a click
    }
    /// Held ms, dx sum and start tile. Made-up flicks, in the range of real ones.
    @Test(arguments: [(160, 450, 0), (140, -450, 6), (100, 120, 2), (65, 60, 2), (90, 160, 2), (100, 220, 2), (90, 330, 0),
                      (110, 380, 0), (75, 90, 2), (120, 340, 2), (100, -180, 2)])
    func flickGoesToTheNeighbour(ms: Int, sum: Int, start: Int) {
        var s = session(start: start)
        s.move(dx: sum)
        #expect(s.release(at: 10 + Double(ms) / 1000) == .jump(start + sum.signum()))
    }
    @Test func smallFlickAndLongDrag() {
        var s = session()
        s.move(dx: 13)
        #expect(s.release(at: 10.08) == .jump(5))
        s.move(dx: 200)
        #expect(s.index(at: 10.2) == 5)
        #expect(s.index(at: 10.3) == 7)
        var end = session(start: 8)
        end.move(dx: 300)
        #expect(end.release(at: 10.1) == .stay)
    }
    @Test func showAndExpiry() {
        var s = session()
        s.move(dx: 90)
        #expect(!s.shouldShow(at: 10.15))
        #expect(s.shouldShow(at: 10.21))
        #expect(!s.isExpired(at: 39))
        #expect(s.isExpired(at: 40))
    }
    /// 11:15:41.868 press, .42.453 release, 74 ms later pressed again and held on.
    @Test func bounceInADrag() {
        var m = HoldMachine()
        m.begin(HoldSession(count: 9, start: 0, units: 70, at: 0))
        m.move(dx: 352)
        m.release(at: 0.585)
        #expect(m.finish(at: 0.64) == nil)
        let joined = m.resume(at: 0.659)
        #expect(joined)
        m.move(dx: -200)
        m.release(at: 1.4)
        #expect(m.finish(at: 1.45) == nil)
        let f = m.finish(at: 1.5)
        #expect(f?.1 == .jump(2) && f?.2 == 1.4)
        #expect(m.session == nil)
    }
    @Test func onlyDoubtfulReleasesWait() {
        func waits(held: Double) -> Bool {
            var m = HoldMachine()
            m.begin(HoldSession(count: 9, start: 4, units: 70, at: 0))
            m.release(at: held)
            return m.finish(at: held) == nil
        }
        #expect(waits(held: 0.028) && waits(held: 0.037))
        #expect(!waits(held: 0.056) && !waits(held: 0.158))      // shortest and longest quick press in the log
        #expect(waits(held: 0.44))
    }
    @Test func realSecondPress() {
        var m = HoldMachine()
        let nothing = m.resume(at: 0)
        #expect(!nothing)
        m.begin(HoldSession(count: 9, start: 2, units: 70, at: 0))
        m.move(dx: 60)
        m.release(at: 0.07)
        let joined = m.resume(at: 0.21)          // 140 ms
        #expect(!joined)
        #expect(m.finish(at: 0.21, force: true)?.1 == .jump(3))
        m.release(at: 0.3)
        #expect(m.finish(at: 9) == nil)
    }
}

@Suite struct OrderTests {
    private func ids(_ o: TileOrder, _ full: String...) -> [String] { o.tiles(fullScreen: full).map(\.id) }
    @Test func onlyFullScreenAppsAndDesktop() {
        #expect(ids(TileOrder(saved: nil)) == ["desktop"])
        #expect(ids(TileOrder(saved: nil), "x.other", "y.other") == ["desktop", "x.other", "y.other"])
    }
    @Test func orderKeptAcrossCloseAndReopen() {
        var o = TileOrder(saved: ["a", "desktop", "cal", "b"], fixed: ["desktop"])
        #expect(ids(o, "b", "cal", "a") == ["a", "desktop", "cal", "b"])
        #expect(ids(o, "b", "a") == ["a", "desktop", "b"])
        o.reorder(visible: ["b", "desktop", "a"])                        // while cal is closed
        #expect(ids(o, "a", "b", "cal") == ["b", "desktop", "cal", "a"])
    }
    @Test func newAppsKeepTheirPlaceWhenSpacesAreRearranged() {
        var o = TileOrder(saved: nil, fixed: ["desktop"])
        let new = o.learn(["x", "y"]), again = o.learn(["y", "x"])
        #expect(new && !again)
        #expect(ids(o, "y", "x") == ["desktop", "x", "y"])
    }
    @Test func listIsFrozenDuringAHold() {
        let o = TileOrder(saved: ["desktop", "a", "b"], fixed: ["desktop"])
        let frozen = o.tiles(fullScreen: ["a", "b"]), now = o.tiles(fullScreen: ["b"])      // a was closed meanwhile
        #expect(TileOrder.target(2, frozen: frozen, now: now) == "b")
        #expect(TileOrder.target(1, frozen: frozen, now: now) == nil)
        #expect(TileOrder.target(7, frozen: frozen, now: now) == nil)
    }
    @Test func inserting() {
        let v = ["desktop", "a", "b"]
        #expect(TileOrder.inserting("n", at: 0, into: v) == ["n", "desktop", "a", "b"])
        #expect(TileOrder.inserting("n", at: 3, into: v) == ["desktop", "a", "b", "n"])
        #expect(TileOrder.inserting("n", at: 99, into: v) == ["desktop", "a", "b", "n"])
        #expect(TileOrder.inserting("a", at: 3, into: v) == ["desktop", "b", "a"])      // has a tile already
        #expect(TileOrder.inserting("a", at: 1, into: v) == v)
        var o = TileOrder(saved: ["cal", "desktop", "z", "a", "b"], fixed: ["desktop"])  // cal had an old place, z is closed
        o.reorder(visible: TileOrder.inserting("cal", at: 2, into: v))
        #expect(ids(o, "a", "b", "cal") == ["desktop", "a", "cal", "b"])
        #expect(o.saved.count == 5 && o.saved.contains("z"))
    }
    @Test func insertionIndex() {
        func at(_ x: Double) -> Int { TileOrder.insertionIndex(x: x, count: 3, pitch: 100) }     // four places, -200 to 200
        #expect(at(-900) == 0 && at(-150) == 0 && at(-50) == 1 && at(50) == 2 && at(150) == 3 && at(900) == 3)
        #expect(TileOrder.insertionIndex(x: 0, count: 0, pitch: 100) == 0)
    }
    @Test func savedOrderIsRepaired() {
        let o = TileOrder(saved: ["b", "b", "x"], fixed: ["desktop", "a", "b"])
        #expect(o.saved == ["b", "x", "desktop", "a"])
    }
    @Test func dragging() {
        let a = ["0", "1", "2", "3"]
        #expect(TileOrder.dragged(a, from: 0, by: 210, pitch: 100) == ["1", "2", "0", "3"])
        #expect(TileOrder.dragged(a, from: 3, by: -900, pitch: 100) == ["3", "0", "1", "2"])
        #expect(TileOrder.dragged(a, from: 1, by: 40, pitch: 100) == a)
        #expect(TileOrder.dragged(a, from: 9, by: 40, pitch: 100) == a)
    }
}

@Suite struct SpaceTests {
    // The shape macOS gives, with made-up numbers.
    private let raw: [[String: Any]] = [[
        "Display Identifier": "D1", "Current Space": ["id64": 945],
        "Spaces": [
            ["id64": 4, "type": 0],
            ["id64": 109, "type": 4, "pid": 965, "TileLayoutManager": ["TileSpaces": [["pid": 965, "TileWindowID": 122]]]],
            ["id64": 945, "type": 4, "pid": [687, 700], "fs_wid": 218],
            ["type": 4],
        ] as [[String: Any]],
    ]]
    @Test func parse() {
        let d = DisplaySpaces.parse(raw)[0]
        #expect(d.spaces.map(\.id) == [4, 109, 945])
        #expect(d.spaces[1].pids == [965])
        #expect(d.spaces[1].windows == [SpaceWindow(id: 122, pid: 965)])
        #expect(d.currentSpace == Space(id: 945, kind: .fullScreen, pids: [687, 700], windows: [SpaceWindow(id: 218, pid: 687)]))
        #expect(DisplaySpaces.parse([[:]])[0].currentSpace == nil)
    }
    @Test func startTile() {
        let t = ["desktop", "a", "b"].map { Tile(id: $0) }
        #expect(StartTile.index(tiles: t, currentKind: .fullScreen, currentTile: "b", frontmost: "a") == 2)
        #expect(StartTile.index(tiles: t, currentKind: .fullScreen, currentTile: "z", frontmost: "a") == 1)
        #expect(StartTile.index(tiles: t, currentKind: .desktop, currentTile: nil, frontmost: "a") == 0)
        #expect(StartTile.index(tiles: t, currentKind: nil, currentTile: nil, frontmost: "a") == 1)
        #expect(StartTile.index(tiles: [], currentKind: nil, currentTile: nil, frontmost: nil) == 0)
        let two = [DisplaySpaces(display: "1", current: 29, spaces: []), DisplaySpaces(display: "2", current: 686, spaces: []), DisplaySpaces(display: "3", current: nil, spaces: [])]
        #expect(DisplaySpaces.shown(two) == [29, 686])
    }
    @Test func grouping() {
        let w = [(1, "t", false), (2, "f", true), (3, "b", true), (4, "f", false)]
            .map { DesktopWindow(id: $0.0, pid: 5, bundleID: $0.1, isVisible: $0.2) }
        #expect(WindowGroup.group(w) == [WindowGroup(id: "f", pid: 5, count: 2, visibleCount: 1),
                                         WindowGroup(id: "b", pid: 5, count: 1, visibleCount: 1),
                                         WindowGroup(id: "t", pid: 5, count: 1, visibleCount: 0)])
    }
    /// Flags as macOS 27.2 gives them.
    @Test func windowPresence() {
        func p(_ tags: UInt64, _ attributes: UInt64, _ hidden: Bool = false) -> WindowPresence? {
            WindowPresence(tags: tags, attributes: attributes, appIsHidden: hidden)
        }
        #expect(p(0x300000100482001, 2) == .visible)            // an ordinary window
        #expect(p(0x1300000100480001, 0) == .minimized)         // in the Dock
        #expect(p(0x300008100480001, 0, true) == .hidden)       // its app is hidden
        #expect(p(0x300000100480c01, 0) == nil)                 // kept by its app, never shown
        #expect(p(0x8140000d000400, 2) == nil)                  // window server
    }
}

private final class MemoryStore: KeyValueStore {
    var d: [String: Any] = [:]
    func object(forKey key: String) -> Any? { d[key] }
    func set(_ value: Any?, forKey key: String) { d[key] = value }
}

@Suite struct TintAndPreferenceTests {
    @Test func dominantColour() {
        let orange: [UInt8] = [230, 120, 80, 255], white: [UInt8] = [255, 255, 255, 255], clear: [UInt8] = [0, 0, 255, 0]
        let c = IconColor.dominant(rgba: Array([white, orange, white, clear, clear, clear].joined()))
        #expect(c.r > 0.85 && c.b < 0.35)
        let g = IconColor.dominant(rgba: Array([white, white].joined()))
        #expect(g.r == g.g && g.g == g.b)
        #expect(IconColor.dominant(rgba: []) == RGB(0.5, 0.5, 0.5))
    }
    @Test func preferences() {
        let store = MemoryStore(), p = Preferences(store: store)
        #expect(p.sensitivity == 4 && p.tintStrength == 0.5 && p.order == nil)
        p.sensitivity = 40; p.tintStrength = -1
        #expect(p.sensitivity == 9 && p.tintStrength == 0)
        p.setColor(.pink, for: "a"); p.setColor(.red, for: "b")
        #expect(Preferences(store: store).color(for: "a") == .pink)
        p.setColor(nil, for: "a")
        #expect(p.color(for: "a") == nil && p.color(for: "b") == .red)
        #expect(Palette.allCases.count == 11)
        #expect(p.instantJump)
        p.instantJump = false
        #expect(!Preferences(store: store).instantJump)
        #expect(!p.showsPictures)
        p.showsPictures = true
        #expect(Preferences(store: store).showsPictures)
    }
    @Test func nothingIsOnBeforeItIsChosen() {
        let p = Preferences(store: MemoryStore())
        #expect(!p.usesMouse && !p.usesTrackpad && !p.wasWelcomed && !p.showsPictures && p.order == nil)
    }
    @Test func strength() {
        #expect(TintStrength.opacity(0) == 0)
        #expect(TintStrength.opacity(5) == 0.75)
    }
}

@Suite struct PacketStreamTests {
    /// Two clicks and two drags, among packets that belong to others.
    @Test func replay() {
        var p = ThumbPacketParser(), hold: HoldSession?, outcomes: [HoldSession.Outcome] = [], furthest: [Int] = []
        for line in packetStream.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 1), t = Double(parts[0])!
            for e in p.parse(hex(String(parts[1])), at: t) {
                switch e {
                case .press: hold = HoldSession(count: 9, start: 4, units: 70, at: t); furthest.append(4)
                case .move(let dx, _): hold!.move(dx: dx); furthest[furthest.count - 1] = max(furthest.last!, hold!.selection.index)
                case .release: outcomes.append(hold!.release(at: t)); hold = nil
                case .cancelled, .tap: Issue.record("unexpected cancel")
                }
            }
        }
        #expect(outcomes.count == 4)
        #expect(outcomes[0] == .click && outcomes[2] == .click)
        #expect(furthest[0] == 4 && furthest[2] == 4)
        #expect(furthest[1] > 4 && furthest[3] == 8)          // right first
        for i in [1, 3] { if case .jump(let n) = outcomes[i] { #expect(n < 4) } else { Issue.record("no jump: \(outcomes[i])") } }
        #expect(hold == nil && !p.isHeld)
    }
}

@Suite struct InstantTests {
    private let order = [4, 686, 524, 114, 630, 109, 34, 29, 435]        // made up: ids come in no order
    @Test func steps() {
        #expect(SpaceSteps.between(686, 114, in: order) == 2)
        #expect(SpaceSteps.between(435, 4, in: order) == -8)
        #expect(SpaceSteps.between(4, 435, in: order) == 8)
        #expect(SpaceSteps.between(29, 29, in: order) == 0)
        #expect(SpaceSteps.between(29, 999, in: order) == nil)
        #expect(SpaceSteps.between(999, 29, in: order) == nil)
        #expect(SpaceSteps.between(1, 1, in: []) == nil)
    }
    @Test func everyPairStaysInside() {
        for a in order.indices { for b in order.indices {
            let n = SpaceSteps.between(order[a], order[b], in: order)!
            #expect(order.indices.contains(a + n) && a + n == b)
        } }
    }
    @Test func signs() {
        #expect(SpaceSteps.eventSign(steps: 3, naturalScrolling: true) == -1)
        #expect(SpaceSteps.eventSign(steps: -3, naturalScrolling: true) == 1)
        #expect(SpaceSteps.eventSign(steps: 3, naturalScrolling: false) == 1)
        #expect(SpaceSteps.eventSign(steps: -3, naturalScrolling: false) == -1)
    }
    @Test func noSecondBurstOnTheWay() {
        var g = BurstGate()
        #expect(g.mayStart(at: 0))
        g.start(target: 114, at: 0)
        let first = g.check(current: 686, at: 0.01), onTheWay = g.check(current: 524, at: 0.03)
        #expect(first == .waiting && onTheWay == .waiting)
        #expect(!g.mayStart(at: 0.03))
        let end = g.check(current: 114, at: 0.05)
        #expect(end == .arrived)
        #expect(!g.mayStart(at: 0.1))        // the order may still change
        #expect(g.mayStart(at: 0.21))
    }
    @Test func burstThatNeverArrives() {
        var g = BurstGate()
        g.start(target: 1, at: 0)
        let late = g.check(current: 2, at: 0.9), over = g.check(current: 2, at: 1)
        #expect(late == .waiting && over == .failed)
        #expect(g.mayStart(at: 1.2))
    }
    /// Quarter-second swipes, as while macOS shows the desktop: the burst must not be given up before the last one.
    @Test(arguments: [1, 2, 5, 8, -8]) func slowSwipesAreWaitedFor(steps: Int) {
        var g = BurstGate()
        g.start(target: 9, steps: steps, at: 0)
        let end = 0.252 * Double(abs(steps)) + 0.13
        for t in stride(from: 0, to: end, by: 0.05) {
            let c = g.check(current: 1, at: t)
            #expect(c == .waiting && !g.mayStart(at: t))
        }
        let there = g.check(current: 9, at: end)
        #expect(there == .arrived)
        g.start(target: 9, steps: steps, at: 10)
        let never = g.check(current: 1, at: 10 + BurstGate.timeout(steps: steps))
        #expect(never == .failed)
    }
    @Test func lateArrival() {
        let w = LateWatch(target: 7, startedAt: 10)
        #expect(w.check(current: 5, at: 11) == nil)
        #expect(w.check(current: 7, at: 11.6) == "Space 7 came late, 1600 ms after the swipes")
        #expect(w.check(current: 5, at: 14) == "Space 7 never came, still at 5 after 4000 ms")
        #expect(w.check(current: nil, at: 13.9) == nil)
    }
    @Test func spacesFromAnUnpluggedDisplay() {
        func all(_ d: [(String, [Int])]) -> [DisplaySpaces] {
            DisplaySpaces.parse(d.map { ["Display Identifier": $0.0, "Spaces": $0.1.map { ["id64": $0, "type": 4] as [String: Any] }] })
        }
        var o = SpaceOrigins()
        o.note(all([("A", [1, 2]), ("B", [3])]), at: 0)
        #expect(o.movedAgo(3, at: 1) == nil)
        o.note(all([("A", [1, 2, 3])]), at: 5)
        o.note(all([("A", [3, 1, 2, 4])]), at: 6)
        #expect(o.movedAgo(3, at: 14) == 9 && o.movedAgo(1, at: 14) == nil && o.movedAgo(4, at: 14) == nil)
        o.note(all([("A", [1])]), at: 7)
        #expect(o.movedAgo(3, at: 14) == nil)
    }
    @Test func recency() {
        var r = SpaceRecency()
        #expect(r.latest(of: [7, 8]) == 7)
        [8, 7, 3, 8, 4].forEach { r.note($0) }
        #expect(r.latest(of: [7, 8]) == 8)
        #expect(r.latest(of: []) == nil)
    }
    @Test func missionControl() {
        #expect(!MissionControl.isOpen(dockLayers: [20]))
        #expect(MissionControl.isOpen(dockLayers: [18, 20, 20, 20]))
    }
    /// Builds the events on this macOS without posting them.
    @Test func swipeEvents() throws {
        for sign: Int32 in [1, -1] {
            for phase: Int32 in [1, 2, 4] {
                let e = try #require(ws_create_dock_swipe(phase, sign))
                func field(_ n: UInt32) -> CGEventField { CGEventField(rawValue: n)! }
                #expect(e.getIntegerValueField(field(55)) == 30)
                #expect(e.getIntegerValueField(field(132)) == Int64(phase))
                #expect((e.getDoubleValueField(field(124)) > 0) == (sign > 0))
                #expect((e.getDoubleValueField(field(129)) != 0) == (phase == 4))
            }
        }
    }
}

@Suite struct PanelLifeTests {
    @Test func staleFadeDoesNothing() {
        var p = PanelLife()
        let shown = p.show(), hidden = p.hide()!
        #expect(p.mayFinishHiding(hidden) && !p.mayCheck(shown))
        let again = p.show()
        #expect(!p.mayFinishHiding(hidden) && p.mayCheck(again) && !p.mayCheck(shown))
        let last = p.hide()!, nothing = p.hide()
        #expect(nothing == nil && p.mayFinishHiding(last) && !p.mayFinishHiding(hidden))
    }
    @Test func showingTwiceNeedsOneHide() {
        var p = PanelLife()
        let a = p.show(), b = p.show()
        #expect(a != b && p.isOpen)
        let h = p.hide()
        #expect(h != nil && !p.isOpen)
    }
    @Test func rebuildsAreLimited() {
        var p = PanelLife()
        let t = p.show(), tries = (0..<4).map { _ in p.mayRebuild(t) }
        #expect(tries == [true, true, false, false])
        let next = p.show(), fresh = p.mayRebuild(next), old = p.mayRebuild(t)
        #expect(fresh && !old)
        _ = p.hide()
        let closed = p.mayRebuild(p.turn)
        #expect(!closed)
    }
}

@Suite struct TripTests {
    @Test func detourOnlyWhenNeeded() {
        #expect(OverviewTrip.detour(current: 686, windowSpace: 4) == 4)
        #expect(OverviewTrip.detour(current: 4, windowSpace: 4) == nil)
        #expect(OverviewTrip.detour(current: 686, windowSpace: nil) == nil)
    }
    @Test func cancelGoesBack() {
        var t = OverviewTrip()
        t.open(at: 686); t.travelled()
        let back = t.close(cancelled: true), twice = t.close(cancelled: true)
        #expect(back == 686 && twice == nil)
    }
    @Test func noReturnAfterAChoiceOrWithoutATrip() {
        var t = OverviewTrip()
        t.open(at: 686); t.travelled()
        let chosen = t.close(cancelled: false)
        t.open(at: 686)
        let stayed = t.close(cancelled: true)      // the user moved, not we
        #expect(chosen == nil && stayed == nil)
    }
}

/// Simulated fingers.
@Suite struct TrackpadTests {
    /// Fingers 1... at a common offset, sampled every 8 ms.
    private func run(_ g: inout TrackpadGesture, _ from: Double, _ to: Double, fingers: Int, dx: Double = 0, dy: Double = 0, size: Double = 9, at origin: (Double, Double) = (0, 0)) -> [InputEvent] {
        let n = max(1, Int(((to - from) / 0.008).rounded()))
        return (0...n).flatMap { i -> [InputEvent] in
            let f = Double(i) / Double(n)
            return g.frame((0..<fingers).map { Touch(id: $0, x: origin.0 + Double($0) * 18 + dx * f, y: origin.1 + dy * f, size: size) }, at: from + (to - from) * f)
        }
    }
    private func sum(_ e: [InputEvent]) -> Int { e.reduce(0) { if case .move(let dx, _) = $1 { $0 + dx } else { $0 } } }

    @Test func slideIsAHold() {
        var g = TrackpadGesture()
        let e = run(&g, 0, 0.5, fingers: 3, dx: 27) + g.frame([], at: 0.51)
        #expect(e.first == .press && e.last == .release && e.filter { $0 == .press || $0 == .release }.count == 2)
        #expect(abs(sum(e) - 210) <= 1)        // 27 mm are three apps at 70 units
        let back = run(&g, 1, 1.5, fingers: 3, dx: -18) + g.frame([], at: 1.51)
        #expect(abs(sum(back) + 140) <= 1)
    }
    @Test func slideMovesTheSelection() {
        var g = TrackpadGesture()
        var s = HoldSession(count: 9, start: 2, units: 70, at: 0)
        for e in run(&g, 0, 0.6, fingers: 3, dx: 28) { if case .move(let dx, _) = e { s.move(dx: dx) } }
        #expect(s.release(at: 0.6) == .jump(5))
    }
    @Test func flickMovesExactlyOne() {
        var g = TrackpadGesture()
        var s = HoldSession(count: 9, start: 2, units: 70, at: 0)
        for e in run(&g, 0, 0.12, fingers: 3, dx: -40) { if case .move(let dx, _) = e { s.move(dx: dx) } }
        #expect(s.release(at: 0.12) == .jump(1))
    }
    @Test func tapOpensTheOverview() {
        var g = TrackpadGesture()
        #expect(run(&g, 0, 0.1, fingers: 3, dx: 0.5) + g.frame([], at: 0.11) == [.tap])
        // Fingers land and lift one after another.
        let one = Touch(id: 0, x: 0, y: 0), two = Touch(id: 1, x: 18, y: 0), three = Touch(id: 2, x: 36, y: 0)
        var e: [InputEvent] = []
        for (t, f) in [(1.0, [one]), (1.02, [one, two]), (1.04, [one, two, three]), (1.1, [one, two, three]), (1.12, [two]), (1.14, [])] { e += g.frame(f, at: t) }
        #expect(e == [.tap])
        #expect((run(&g, 2, 2.6, fingers: 3) + g.frame([], at: 2.61)).isEmpty)        // a long rest is no tap
    }
    @Test func theRestBelongsToMacOS() {
        var g = TrackpadGesture()
        #expect((run(&g, 0, 0.4, fingers: 3, dx: 4, dy: 30) + g.frame([], at: 0.41)).isEmpty)        // up
        #expect((run(&g, 1, 1.4, fingers: 4, dx: 40) + g.frame([], at: 1.41)).isEmpty)
        #expect((run(&g, 2, 2.4, fingers: 2, dx: 40) + g.frame([], at: 2.41)).isEmpty)
        #expect((run(&g, 3, 3.1, fingers: 1) + g.frame([], at: 3.11)).isEmpty)
        // A third finger that joins a scroll late.
        #expect((run(&g, 4, 4.5, fingers: 2, dy: 20) + run(&g, 4.51, 4.9, fingers: 3, dx: 30) + g.frame([], at: 5)).isEmpty)
    }
    @Test func fingersThatComeAndGo() {
        var g = TrackpadGesture()
        var e = run(&g, 0, 0.3, fingers: 3, dx: 10)
        #expect(g.frame([Touch(id: 0, x: 10, y: 0), Touch(id: 1, x: 28, y: 0)], at: 0.31).isEmpty)        // one frame without a finger
        #expect(sum(g.frame([0, 1, 2].map { Touch(id: $0, x: 10 + Double($0) * 18, y: 0) }, at: 0.32)) == 0 && g.isHolding)
        _ = g.frame([Touch(id: 0, x: 10, y: 0)], at: 0.4)
        #expect(g.frame([Touch(id: 0, x: 60, y: 0)], at: 0.45) == [.release])        // the finger left behind moves nothing
        #expect(run(&g, 0.46, 0.6, fingers: 1, dx: 30).isEmpty)
        _ = g.frame([], at: 0.7)
        e = run(&g, 1, 1.3, fingers: 3, dx: 10)
        #expect(e.first == .press && run(&g, 1.31, 1.5, fingers: 4) == [.cancelled])
        #expect(run(&g, 1.51, 1.7, fingers: 3, dx: 20).isEmpty)        // not before all fingers were up
    }
    @Test func palmsAndLostTrackpad() {
        var g = TrackpadGesture()
        #expect((run(&g, 0, 0.1, fingers: 3, size: 30) + g.frame([], at: 0.11)).isEmpty)
        _ = run(&g, 1, 1.3, fingers: 3, dx: 10)
        let cut = g.reset(), again = g.reset()
        #expect(cut && !again)
        #expect(run(&g, 2, 2.3, fingers: 3, dx: 10).first == .press)
    }
}

@Suite struct PictureTallyTests {
    @Test func countsOnly() {
        var t = PictureTally()
        #expect(t.isEmpty && t.summary == "0 taken")
        for o in [PictureTally.Outcome.taken, .failed, .taken, .stopped] { t.add(o) }
        #expect(t.summary == "2 taken, 1 failed, 1 stopped" && t.count(.forbidden) == 0)
    }
}

/// Made-up movements, in the range of real ones: short and long swipes, a tap, a scroll and a pinch.
@Suite struct TouchRangeTests {
    /// Fingers land one after another; `path` gives the shared movement in mm at a time from 0 to 1.
    private func play(landing: [Double], length: Double, sizes: [Double] = [7, 8, 9], _ path: (Double) -> (x: Double, y: Double)) -> [InputEvent] {
        var g = TrackpadGesture(), out: [InputEvent] = []
        for i in 0...Int(length / 0.008) {
            let t = Double(i) * 0.008, p = path(t / length)
            out += g.frame(landing.indices.filter { t >= landing[$0] }.map { Touch(id: $0, x: 40 + Double($0) * 18 + p.x, y: 40 + p.y, size: sizes[$0]) }, at: t)
        }
        return out + g.frame([], at: length + 0.008)
    }
    private func distance(_ e: [InputEvent]) -> Int { e.reduce(0) { if case .move(let dx, _) = $1 { $0 + dx } else { $0 } } }

    @Test func swipes() {
        for (length, dx, dy) in [(0.06, -17.0, -5.0), (0.11, 23.0, 6.5), (0.25, 26.0, 5.0), (0.15, -35.0, -8.0), (0.55, 13.0, 1.0)] {
            let e = play(landing: [0, 0.008, min(0.04, length / 5)], length: length) { ($0 * dx, $0 * dy) }
            #expect(e.first == .press && e.last == .release && (distance(e) > 0) == (dx > 0) && abs(distance(e)) >= Int(HoldSession.flickNudge))
        }
    }
    @Test func tapsAndOthers() {
        #expect(play(landing: [0, 0.008, 0.016], length: 0.14) { _ in (0.1, 0.2) } == [.tap])
        #expect(play(landing: [0, 0.008], length: 0.1) { _ in (0, 0) }.isEmpty)
        #expect(play(landing: [0, 0.01], length: 0.45) { ($0 * 6, $0 * 29) }.isEmpty)          // scroll
        #expect(play(landing: [0, 0.09], length: 0.4, sizes: [8, 16]) { ($0 * 2, $0 * -5) }.isEmpty)  // pinch with the thumb
    }
}

/// Two displays, with made-up Spaces.
@Suite struct TwoDisplayTests {
    private func space(_ id: Int, _ type: Int, _ pid: Int = 0) -> [String: Any] { ["id64": id, "type": type, "pid": pid, "fs_wid": id * 10] }
    private var raw: [[String: Any]] {
        [["Display Identifier": "MAIN", "Current Space": ["id64": 435], "Spaces": [space(4, 0), space(524, 4, 11), space(435, 4, 12)]],
         ["Display Identifier": "SECOND", "Current Space": ["id64": 686], "Spaces": [space(686, 4, 13), space(1047, 0)]]]
    }
    @Test func eachDisplayHasItsOwnSpaces() {
        let all = DisplaySpaces.parse(raw)
        let main = DisplaySpaces.of("MAIN", in: all)!, second = DisplaySpaces.of("SECOND", in: all)!
        #expect(main.currentSpace?.id == 435 && second.currentSpace?.id == 686)
        #expect(SpaceSteps.between(686, 1047, in: second.spaces.map(\.id)) == 1)
        #expect(SpaceSteps.between(686, 435, in: second.spaces.map(\.id)) == nil)         // never a swipe towards the other display
        #expect(DisplaySpaces.shown(all) == [435, 686])
    }
    @Test func unpluggedOrShared() {
        #expect(DisplaySpaces.of("SECOND", in: DisplaySpaces.parse([raw[0]]))?.display == "MAIN")       // it went away
        let shared = DisplaySpaces.parse([["Display Identifier": "Main", "Current Space": ["id64": 4], "Spaces": [space(4, 0), space(524, 4, 11)]]])
        #expect(DisplaySpaces.of("MAIN", in: shared) == DisplaySpaces.of("SECOND", in: shared) && DisplaySpaces.of("MAIN", in: shared)?.spaces.count == 2)
        #expect(DisplaySpaces.of("MAIN", in: []) == nil)
    }
    @Test func ordersAreSeparate() {
        var o = DisplayOrders(saved: nil, seed: ["b", "desktop", "a"])
        #expect(o.order("X").tiles(fullScreen: ["a", "b"]).map(\.id) == ["b", "desktop", "a"])         // as before there were two
        o.reorder(visible: ["a", "b", "desktop"], on: "X")
        #expect(o.order("X").saved == ["a", "b", "desktop"] && o.order("Y").saved == ["b", "desktop", "a"])
        let new = o.learn(["c"], on: "Y"), again = o.learn(["c"], on: "Y")
        #expect(new && !again && !o.order("X").saved.contains("c"))
        #expect(DisplayOrders(saved: o.saved, seed: nil).order("X").saved == ["a", "b", "desktop"])
        #expect(DisplayOrders(saved: nil, seed: nil).order("X").saved == ["desktop"])
    }
    @Test func names() {
        #expect(DisplayNames.unique(["MAIN", "Built-in"]) == ["MAIN", "Built-in"])
        #expect(DisplayNames.unique(["MAIN", "Built-in", "MAIN"]) == ["MAIN (1)", "Built-in", "MAIN (2)"])
    }
}

@Suite struct LogFileTests {
    private func mode(_ u: URL) -> Int { (try? FileManager.default.attributesOfItem(atPath: u.path)[.posixPermissions] as? Int) ?? -1 }
    private func text(_ u: URL) -> String { (try? String(contentsOf: u, encoding: .utf8)) ?? "" }
    private func inTemporaryFolder(_ work: (URL, URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try work(folder, folder.appendingPathComponent("a.log"))
    }
    @Test func newFileIsPrivate() throws {
        try inTemporaryFolder { folder, file in
            let log = LogFile(file, limit: 1000)
            log.append("one"); log.append("two")
            #expect(text(file) == "one\ntwo\n")
            #expect(mode(folder) == 0o700 && mode(file) == 0o600)
        }
    }
    @Test func oldFileBecomesPrivateAndKeepsItsLines() throws {
        try inTemporaryFolder { folder, file in
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
            FileManager.default.createFile(atPath: file.path, contents: Data("old\n".utf8), attributes: [.posixPermissions: 0o644])
            LogFile(file, limit: 1000).append("new")
            #expect(text(file) == "old\nnew\n")
            #expect(mode(folder) == 0o700 && mode(file) == 0o600)
        }
    }
    @Test func trimKeepsTheNewerLinesAndStaysPrivate() throws {
        try inTemporaryFolder { _, file in
            let log = LogFile(file, limit: 100)
            for i in 10..<40 { log.append("line \(i)") }
            let kept = text(file)
            #expect(kept.utf8.count <= 100 && kept.hasPrefix("line ") && kept.hasSuffix("line 39\n"))
            #expect(mode(file) == 0o600)
            try FileManager.default.removeItem(at: file)
            log.append("lost"); log.append("back")
            #expect(text(file) == "back\n")
            #expect(mode(file) == 0o600)
        }
    }
}
