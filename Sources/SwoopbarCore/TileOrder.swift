import Foundation

public enum AppID {
    public static let desktop = "desktop"
    public static let finder = "com.apple.finder"
}

public struct Tile: Identifiable, Equatable {
    public let id: String
    public init(id: String) { self.id = id }
}

/// The order of the tiles, kept by bundle id.
public struct TileOrder: Equatable {
    /// Starts with the desktop alone; apps get their place when they are first seen in full screen.
    public static let fixed = [AppID.desktop]

    public private(set) var saved: [String]
    public let fixedIDs: [String]

    public init(saved: [String]?, fixed: [String] = TileOrder.fixed) {
        fixedIDs = fixed
        var seen = Set<String>()
        var order = (saved ?? fixed).filter { seen.insert($0).inserted }
        for id in fixed where seen.insert(id).inserted { order.append(id) }
        self.saved = order
    }

    /// Only what is full screen right now, plus the desktop. A closed app keeps its place in `saved`.
    public func tiles(fullScreen: [String]) -> [Tile] {
        let open = Set(fullScreen + [AppID.desktop])
        var known = Set(saved)
        return (saved.filter(open.contains) + fullScreen.filter { known.insert($0).inserted }).map(Tile.init)
    }

    /// Gives new full-screen apps a place at the end, so that they do not move when macOS rearranges its Spaces.
    /// True if anything was new.
    public mutating func learn(_ fullScreen: [String]) -> Bool {
        let before = saved.count
        for id in fullScreen where !saved.contains(id) { saved.insert(id, at: place(of: id)) }
        return saved.count != before
    }

    /// A pair starts where the first of its apps was. An app that leaves a pair and had no place of its own stays next to it.
    private func place(of new: String) -> Int {
        let near = TileID.isPair(new) ? saved.firstIndex(where: TileID.apps(new).contains) : saved.firstIndex { TileID.isPair($0) && TileID.apps($0).contains(new) }
        return near.map { $0 + 1 } ?? saved.count
    }

    /// A pair that was made by dropping on `target` takes its place.
    public mutating func placePair(_ pair: String, at target: String) {
        saved.removeAll { $0 == pair }
        saved.insert(pair, at: saved.firstIndex(of: target) ?? saved.count)
    }

    /// The list stands still during a hold. The app to jump to at the end of it, or nil if it is gone by then.
    public static func target(_ index: Int, frozen: [Tile], now: [Tile]) -> String? {
        frozen.indices.contains(index) && now.contains(frozen[index]) ? frozen[index].id : nil
    }

    /// Save a new order of the visible tiles. Tiles that are not visible now keep their slots.
    public mutating func reorder(visible: [String]) {
        let set = Set(visible), before = saved.filter(set.contains)
        var next = visible.makeIterator()
        var order = saved.map { set.contains($0) ? next.next()! : $0 }
        while let id = next.next() { order.append(id) }
        // The apps of a pair that was moved come along, so that they are there when it is split.
        if before.count == visible.count, before != visible,
           let moved = visible.first(where: { id in TileID.isPair(id) && before.filter { $0 != id } == visible.filter { $0 != id } }) {
            let hidden = TileID.apps(moved).filter { !set.contains($0) && order.contains($0) }
            order.removeAll(where: hidden.contains)
            order.insert(contentsOf: hidden, at: order.firstIndex(of: moved)! + 1)
        }
        saved = order
    }

    /// The visible ids after dropping one from below into gap `index` (0 is before the first tile).
    public static func inserting(_ id: String, at index: Int, into visible: [String]) -> [String] {
        let i = min(visible.count, max(0, index))
        return visible[..<i].filter { $0 != id } + [id] + visible[i...].filter { $0 != id }
    }

    /// The gap under the pointer. `x` is measured from the middle of the row, which grows by one place while the gap is open.
    public static func insertionIndex(x: Double, count: Int, pitch: Double) -> Int {
        guard pitch > 0 else { return 0 }
        return min(count, max(0, Int(((x + Double(count + 1) * pitch / 2) / pitch).rounded(.down))))
    }

    /// The array after dragging one element by a horizontal distance.
    public static func dragged<T>(_ items: [T], from index: Int, by distance: Double, pitch: Double) -> [T] {
        guard items.indices.contains(index), pitch > 0 else { return items }
        let target = min(items.count - 1, max(0, index + Int((distance / pitch).rounded())))
        var out = items
        out.insert(out.remove(at: index), at: target)
        return out
    }
}
