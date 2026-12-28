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

    /// Where to let go: over the half that the app shall get.
    public static func spot(_ b: Box, _ side: PairSide) -> Point { .init(x: b.middle.x + b.width * (side == .left ? -0.25 : 0.25), y: b.middle.y) }
    /// The way of the pointer: a small first step, so that macOS sees a drag, then on to its half of the other thumbnail. If that is the
    /// far half, it passes the thumbnail and comes back from that side. Longer ways take more steps, but also longer ones:
    /// at 12 more for each thumbnail that is passed, a way past seven of them took over two seconds.
    public static func path(from a: Box, to b: Box, side: PairSide, steps least: Int = 45) -> [Point] {
        let start = a.middle, end = spot(b, side), from = follow(start, to: end, limit: 8)
        func leg(_ p: Point, _ q: Point, _ steps: Int) -> [Point] {
            (1...steps).map { i in
                let t = Double(i) / Double(steps), s = t * t * (3 - 2 * t)
                return .init(x: p.x + (q.x - p.x) * s, y: p.y + (q.y - p.y) * s)
            }
        }
        func steps(_ q: Point) -> Int { min(120, least + Int(max(0, abs(q.x - start.x) / max(1, a.width) - 1.1) * 4)) }
        let natural: PairSide = start.x > b.middle.x ? .right : .left
        guard side != natural else { return [from] + leg(from, end, steps(end)) }
        let past = Point(x: b.middle.x + b.width * (side == .left ? -0.7 : 0.7), y: b.middle.y)
        return [from] + leg(from, past, steps(past)) + leg(past, end, max(10, least / 3))
    }
    /// macOS names a thumbnail after both apps while it would join them. True if `first` comes before `second` there, nil if that cannot be told.
    public static func isNamedFirst(_ first: String, before second: String, in name: String) -> Bool? {
        guard !first.isEmpty, !second.isEmpty, first != second, let a = name.range(of: first), let b = name.range(of: second), a.lowerBound != b.lowerBound else { return nil }
        return a.lowerBound < b.lowerBound
    }
    /// One step after a thumbnail that made room, never longer than `limit`.
    public static func follow(_ p: Point, to end: Point, limit: Double) -> Point {
        let x = end.x - p.x, y = end.y - p.y, d = (x * x + y * y).squareRoot()
        return d <= limit ? end : .init(x: p.x + x / d * limit, y: p.y + y / d * limit)
    }
    public static func middle(_ b: Box) -> Point { b.middle }

    // MARK: From the bar of one display to the bar of another

    /// The way between two points on displays that touch: through the edge they share, never over a corner where there is no display,
    /// because the pointer would stop there. nil if they do not touch.
    public static func way(from a: Point, on d: Box, to b: Point, on e: Box, steps: Int = 24) -> [Point]? {
        let inset = 12.0
        func door(_ low: Double, _ high: Double, _ p: Double, _ q: Double) -> Double? {
            high - low > 2 * inset ? min(max((p + q) / 2, low + inset), high - inset) : nil
        }
        var near: Point, far: Point
        let toRight = abs(d.x + d.width - e.x) < 2, toLeft = abs(e.x + e.width - d.x) < 2
        let down = abs(d.y + d.height - e.y) < 2, up = abs(e.y + e.height - d.y) < 2
        if toRight || toLeft, let y = door(max(d.y, e.y), min(d.y + d.height, e.y + e.height), a.y, b.y) {
            let edge = toRight ? e.x : d.x, s = toRight ? 1.0 : -1
            near = .init(x: edge - s * 3, y: y); far = .init(x: edge + s * 3, y: y)
        } else if down || up, let x = door(max(d.x, e.x), min(d.x + d.width, e.x + e.width), a.x, b.x) {
            let edge = down ? e.y : d.y, s = down ? 1.0 : -1
            near = .init(x: x, y: edge - s * 3); far = .init(x: x, y: edge + s * 3)
        } else { return nil }
        func length(_ p: Point, _ q: Point) -> Double { ((p.x - q.x) * (p.x - q.x) + (p.y - q.y) * (p.y - q.y)).squareRoot() }
        func leg(_ p: Point, _ q: Point, _ n: Int) -> [Point] { (1...n).map { if $0 == n { return q }; let t = Double($0) / Double(n); return .init(x: p.x + (q.x - p.x) * t, y: p.y + (q.y - p.y) * t) } }
        let first = follow(a, to: near, limit: 8), one = length(first, near), two = length(far, b), share = one / max(1, one + two)
        let n = min(max(3, Int(Double(steps) * share)), max(3, steps - 3))
        return [first] + leg(first, near, n) + [far] + leg(far, b, max(3, steps - n))
    }
    /// A free place in the bar after the last thumbnail, away from the button for a new desktop in the corner. On a thumbnail macOS would
    /// join the two instead. nil if there is no room.
    public static func landing(_ row: [Thumbnail], in display: Box) -> Point? {
        guard let last = row.map(\.box).max(by: { $0.x < $1.x }) else { return nil }
        let end = last.x + last.width, room = display.x + display.width - end - 110
        return room < 30 ? nil : .init(x: end + min(room, last.width * 0.6), y: last.middle.y)
    }
    /// The thumbnails that were there before, among those that are there now, or nil if one is missing, renamed or in another place.
    /// One more may have come: the one that is dragged.
    public static func residents(_ before: [String], in now: [Thumbnail]) -> [Thumbnail]? {
        guard now.count == before.count || now.count == before.count + 1 else { return nil }
        for skip in now.count == before.count ? [-1] : Array(now.indices.reversed()) {
            let left = now.enumerated().filter { $0.offset != skip }.map(\.element)
            if left.map(\.name) == before { return left }
        }
        return nil
    }

    /// Whether the Spaces that had nothing to do with it are still in the same order.
    public static func othersKept(_ before: [Int], _ after: [Int], except: Set<Int>) -> Bool {
        let was = before.filter { !except.contains($0) }, set = Set(was)
        return after.filter(set.contains) == was
    }
}
