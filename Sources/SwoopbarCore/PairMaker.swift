import Foundation

public enum PairSide: Equatable, Sendable { case left, right }

public struct PairWindow: Equatable, Sendable {
    public let id: Int, pid: Int32
    public init(id: Int, pid: Int32) { self.id = id; self.pid = pid }
}

/// What splitting a pair needs from macOS. Tests use a made-up one.
@MainActor public protocol PairWorld: AnyObject {
    func isFullScreen(_ w: PairWindow) -> Bool
    /// False for half of a pair that has not grown to the whole screen.
    func fillsScreen(_ w: PairWindow) -> Bool
    /// The full-screen Space that holds both.
    func together(_ a: PairWindow, _ b: PairWindow) -> Int?
    func leave(_ w: PairWindow) async -> Bool
    func enter(_ w: PairWindow) async -> Bool
    /// The user did something else meanwhile.
    var isStopped: Bool { get }
}

/// Makes two full-screen Spaces of one that two apps share. If a step fails, both windows go back to how they were.
@MainActor public enum PairMaker {
    public enum Outcome: Equatable, Sendable {
        case done
        case refused                 // they do not share a Space
        case undone                  // it did not work, and both are as before
        case stuck                   // it did not work, and at least one is not as before
    }
    public static func split(_ a: PairWindow, _ b: PairWindow, in world: some PairWorld) async -> Outcome {
        guard a != b, world.together(a, b) != nil else { return .refused }
        if world.isStopped { return .undone }
        guard await world.leave(a) else {
            if world.together(a, b) != nil { return .undone }
            return await restore([a, b], in: world) ? .done : .stuck
        }
        // From here on the end is the same, also if the user stopped: half way is never left alone.
        return await restore([b, a], in: world) ? .done : .stuck
    }
    /// Two tries for each window. True if each has the whole screen.
    private static func restore(_ windows: [PairWindow], in world: some PairWorld) async -> Bool {
        func isRight(_ w: PairWindow) -> Bool { world.isFullScreen(w) && world.fillsScreen(w) }
        for _ in 0..<2 {
            for w in windows where !isRight(w) {
                // A half that stayed behind has to leave before it can have the whole screen.
                if world.isFullScreen(w) { _ = await world.leave(w) }
                if !world.isFullScreen(w) { _ = await world.enter(w) }
            }
            if windows.allSatisfy(isRight) { return true }
        }
        return false
    }
}

/// Where a dragged tile would join another one.
public enum JoinAim {
    /// The part of a tile, from its edge, that still belongs to the gap beside it.
    public static let edge = 0.18
    /// Short: it only keeps the mark from flashing on the tiles that a fast drag passes.
    public static let dwell = 0.1
    /// `x` is measured from the middle of the row. nil between the tiles and near their edges, where a drop changes the order.
    public static func target(x: Double, count: Int, tile: Double, gap: Double) -> Int? {
        let pitch = tile + gap, at = x + (Double(count) * pitch - gap) / 2
        guard count > 0, tile > 0, at >= 0 else { return nil }
        let i = Int(at / pitch), part = (at - Double(i) * pitch) / tile
        return i < count && (edge...(1 - edge)).contains(part) ? i : nil
    }
    /// The place of a tile dragged from `from`. It passes a tile it could join only at the far edge of it, so that this one never moves
    /// away from the pointer; any other tile at its middle.
    public static func landing(x: Double, from: Int, count: Int, tile: Double, gap: Double, canJoin: (Int) -> Bool) -> Int {
        let pitch = tile + gap, at = x + (Double(count) * pitch - gap) / 2
        var to = from
        func far(_ i: Int) -> Double { canJoin(i) ? 1 - edge + 0.005 : 0.5 }        // just past the mark, never on it
        while to + 1 < count, at >= Double(to + 1) * pitch + tile * far(to + 1) { to += 1 }
        if to == from { while to > 0, at <= Double(to - 1) * pitch + tile * (1 - far(to - 1)) { to -= 1 } }
        return to
    }
    /// For a tile from below, which opens a gap in the row. `tile` is the width as drawn now, `open` the gap that is open now.
    /// Over the middle of a tile that can be joined nothing moves; elsewhere the gap goes to the nearest edge.
    public static func gap(x: Double, count: Int, tile: Double, gap: Double, open: Int?, canJoin: (Int) -> Bool) -> (gap: Int?, target: Int?) {
        guard count > 0, tile > 0 else { return (0, nil) }
        let pitch = tile + gap, slots = count + (open == nil ? 0 : 1), at = x + (Double(slots) * pitch - gap) / 2
        guard at >= 0 else { return (0, nil) }
        let slot = Int(at / pitch), part = (at - Double(slot) * pitch) / tile
        guard slot < slots else { return (count, nil) }
        if slot == open { return (open, nil) }
        let i = open.map { slot > $0 ? slot - 1 : slot } ?? slot
        if canJoin(i), (edge...(1 - edge)).contains(part) { return (open, i) }
        return (part < 0.5 ? i : i + 1, nil)
    }
    /// The half under the pointer. Around the middle the last one stays, so that the mark does not flicker.
    public static func side(x: Double, tile i: Int, slots: Int, tile: Double, gap: Double, last: PairSide?) -> PairSide {
        let pitch = tile + gap, middle = Double(i) * pitch + tile / 2 - (Double(slots) * pitch - gap) / 2
        if let last, abs(x - middle) < tile * 0.05 { return last }
        return x < middle ? .left : .right
    }
    /// A pair takes no third app, and the desktop takes none at all.
    public static func canJoin(_ moving: String, _ tile: String) -> Bool {
        moving != tile && ![moving, tile].contains { $0 == AppID.desktop || TileID.isPair($0) }
    }
}
