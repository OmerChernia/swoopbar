import Foundation

/// The thumbnails at the top of Mission Control. macOS makes one shared Space of two when one is dropped on the other there.
/// Everything here was observed on macOS 27.2 and is not documented, so each step is checked before the next one.
public enum SpacesBar {
    /// Counted from the top left, like the pointer.
    public struct Box: Equatable, Sendable {
        public let x, y, width, height: Double
        public init(x: Double, y: Double, width: Double, height: Double) { self.x = x; self.y = y; self.width = width; self.height = height }
        public func covers(x p: Double, margin: Double = 0) -> Bool { p >= x - margin && p <= x + width + margin }
        var middle: Point { .init(x: x + width / 2, y: y + height / 2) }
    }
    public struct Point: Equatable, Sendable {
        public let x, y: Double
        public init(x: Double, y: Double) { self.x = x; self.y = y }
    }
    /// What Accessibility says about a thumbnail.
    public struct Raw: Equatable, Sendable {
        public let name: String, position: Point, width, height: Double
        public init(name: String, position: Point, width: Double, height: Double) { self.name = name; self.position = position; self.width = width; self.height = height }
    }
    public struct Thumbnail: Equatable, Sendable {
        public let name: String, box: Box
        public init(name: String, box: Box) { self.name = name; self.box = box }
    }

    /// macOS 27 gives the middle of a thumbnail as its position, others may give the corner. The row lies around the middle of the
    /// display, which tells the two apart. nil if neither fits: then nothing is known for certain.
    public static func row(_ raw: [Raw], in display: Box) -> [Thumbnail]? {
        for share in [0.5, 0] {
            let all = raw.map { r in Thumbnail(name: r.name, box: Box(x: r.position.x - r.width * share, y: r.position.y - r.height * share, width: r.width, height: r.height)) }
            guard let l = all.map(\.box.x).min(), let r = all.map({ $0.box.x + $0.box.width }).max() else { return nil }
            if abs((l + r) / 2 - display.middle.x) < 12 { return all }
        }
        return nil
    }
    /// Big enough to be the open bar, and entirely on the display.
    public static func canGrab(_ b: Box, in display: Box) -> Bool {
        b.height > 45 && b.width > 45 && b.x >= display.x && b.x + b.width <= display.x + display.width && b.y >= display.y - 2 && b.y + b.height <= display.y + display.height / 2
    }

    /// Why the thumbnails cannot be matched to the Spaces by their places, or nil. `apps` is what the apps of each Space are called.
    public static func doubt(names: [String], apps: [[String]]) -> String? {
        guard names.count == apps.count else { return "\(names.count) thumbnails for \(apps.count) Spaces" }
        func fits(_ i: Int, _ at: Int) -> Bool { apps[i].contains { !$0.isEmpty && names[at].localizedCaseInsensitiveContains($0) } }
        // Many thumbnails carry the title of a window. One with the name of an app that belongs elsewhere means another order.
        for i in names.indices where !fits(i, i) {
            if names.indices.contains(where: { $0 != i && fits(i, $0) && !fits($0, $0) }) { return "another order" }
        }
        return nil
    }
    /// The half for the app that is dragged: it comes from that side.
    public static func side(from i: Int, to j: Int) -> PairSide { i > j ? .right : .left }

    /// May the drop happen here? `a` and `b` are the places of the two now, `before` the names from before the drag, with the two at `pair`.
    /// Every other Space has to be in the row still, by its name, and not under the pointer. Nil is yes, anything else says why not.
    public static func objection(before: [String], pair: (Int, Int), now: [Thumbnail], a: Int, b: Int, x: Double) -> String? {
        guard now.count == before.count else { return "the row has changed" }
        var left = before.indices.filter { $0 != pair.0 && $0 != pair.1 }.map { before[$0] }
        for (k, t) in now.enumerated() {
            let under = t.box.covers(x: x, margin: 4)
            if under, k != a, k != b { return "another Space was under the pointer" }
            guard k != a, k != b else { continue }
            guard let i = left.firstIndex(of: t.name) else { return "an unknown thumbnail" }
            left.remove(at: i)
        }
        return now.indices.contains(b) && now[b].box.covers(x: x) ? nil : "not on the other thumbnail"
    }

    /// The way of the pointer: a small first step, so that macOS sees a drag, then on to the middle of the other thumbnail. Longer ways take more steps.
    public static func path(from a: Box, to b: Box) -> [Point] {
        let start = a.middle, end = b.middle, from = follow(start, to: end, limit: 8)
        let far = max(0, abs(end.x - start.x) / max(1, a.width) - 1.1), steps = min(120, 45 + Int(far * 12))
        return [from] + (1...steps).map { i in
            let t = Double(i) / Double(steps), s = t * t * (3 - 2 * t)
            return .init(x: from.x + (end.x - from.x) * s, y: from.y + (end.y - from.y) * s)
        }
    }
    /// One step after a thumbnail that made room, never longer than `limit`.
    public static func follow(_ p: Point, to end: Point, limit: Double) -> Point {
        let x = end.x - p.x, y = end.y - p.y, d = (x * x + y * y).squareRoot()
        return d <= limit ? end : .init(x: p.x + x / d * limit, y: p.y + y / d * limit)
    }
    public static func middle(_ b: Box) -> Point { b.middle }

    /// Whether the Spaces that had nothing to do with it are still in the same order.
    public static func othersKept(_ before: [Int], _ after: [Int], except: Set<Int>) -> Bool {
        let was = before.filter { !except.contains($0) }, set = Set(was)
        return after.filter(set.contains) == was
    }
}
