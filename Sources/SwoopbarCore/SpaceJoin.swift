import CoreGraphics
import Foundation

/// The place of one window in a full-screen Space: the whole of it, or a half. macOS calls it a tile.
public struct SpaceTile: Equatable, Sendable {
    public let space: Int, id: Int, window: Int
    public let x: Double, width: Double, height: Double
    /// The narrowest that its app allows, 0 if macOS does not say.
    public let minWidth: Double
    public init(space: Int, id: Int, window: Int, x: Double, width: Double, height: Double, minWidth: Double = 0) {
        self.space = space; self.id = id; self.window = window; self.x = x; self.width = width; self.height = height; self.minWidth = minWidth
    }
    /// Reads the dictionaries that SkyLight returns. Anything unexpected is skipped.
    public static func parse(_ raw: [[String: Any]]) -> [SpaceTile] {
        func number(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }
        return raw.flatMap { $0["Spaces"] as? [[String: Any]] ?? [] }.flatMap { s in
            ((s["TileLayoutManager"] as? [String: Any])?["TileSpaces"] as? [[String: Any]] ?? []).compactMap { t in
                guard let space = s["id64"] as? Int, let id = t["id64"] as? Int, let window = t["TileWindowID"] as? Int else { return nil }
                let r = t["TileRect"] as? [String: Any], least = (t["SizeConstraints"] as? [String: Any])?["Min"] as? [String: Any]
                return SpaceTile(space: space, id: id, window: window, x: number(r?["X"]) ?? 0, width: number(r?["Width"]) ?? 0, height: number(r?["Height"]) ?? 0,
                                 minWidth: number(least?["Width"]) ?? 0)
            }
        }
    }
}

/// Two full-screen apps that get one shared Space by a request. macOS gives no answer to it, so the lists of Spaces and tiles have to show it.
public enum SpaceJoin {
    /// Both windows and nothing else are in that Space, from left to right.
    public static func pair(_ a: Int, _ b: Int, in space: Int, _ tiles: [SpaceTile]) -> [SpaceTile]? {
        let here = tiles.filter { $0.space == space }.sorted { $0.x < $1.x }
        return here.count == 2 && Set(here.map(\.window)) == [a, b] && tiles.filter { [a, b].contains($0.window) }.count == 2 ? here : nil
    }
    /// The half of a window. nil as long as one of the two still has the whole width.
    public static func side(of window: Int, _ pair: [SpaceTile]) -> PairSide? {
        guard pair.count == 2, pair[1].x > pair[0].x, pair.allSatisfy({ $0.width > 0 }), pair[0].x + pair[0].width <= pair[1].x + 1 else { return nil }
        return pair[0].window == window ? .left : pair[1].window == window ? .right : nil
    }

    public enum Halves: Equatable, Sendable {
        case even
        /// One app allows no less than it has.
        case forced
        case uneven
    }
    /// macOS makes equal halves only if the usual widths of the two windows differ by less than 55 to 45, else it shares the screen in that proportion.
    public static func halves(_ pair: [SpaceTile]) -> Halves {
        guard pair.count == 2, let wide = pair.max(by: { $0.width < $1.width }) else { return .uneven }
        let half = (pair[0].width + pair[1].width) / 2
        if wide.width <= half * 1.04 { return .even }
        return wide.minWidth > half && wide.width <= wide.minWidth * 1.03 ? .forced : .uneven
    }
    /// The width to ask for, for the left one of the two.
    public static func half(_ pair: [SpaceTile]) -> Double { (pair.map(\.width).reduce(0, +) / 2).rounded() }

    /// Each window is where its tile is, so that they neither overlap nor leave a gap. Some apps, like a terminal, stay a few points smaller.
    public static func follow(_ tiles: [SpaceTile], _ frames: [CGRect]) -> Bool {
        !tiles.isEmpty && tiles.count == frames.count && zip(tiles, frames).allSatisfy { t, f in
            abs(f.minX - t.x) <= 24 && f.width >= t.width - 24 && f.maxX <= t.x + t.width + 3
        }
    }

    /// The Space that one of the two left may be taken away: full screen, without a window or a tile, on one display only and not in view.
    public static func canRemove(_ space: Int, _ all: [DisplaySpaces], _ tiles: [SpaceTile]) -> Bool {
        let found = all.flatMap(\.spaces).filter { $0.id == space }
        guard found.count == 1, let s = found.first, s.kind == .fullScreen, s.windows.isEmpty else { return false }
        return !all.contains { $0.current == space || $0.current == nil } && !tiles.contains { $0.space == space }
    }
}
