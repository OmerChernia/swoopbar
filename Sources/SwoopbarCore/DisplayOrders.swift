/// Each display keeps its own order of tiles. A display that is new starts from `seed`, the order from before there was one for each.
public struct DisplayOrders: Equatable {
    public private(set) var saved: [String: [String]]
    private let seed: [String]?
    public init(saved: [String: [String]]?, seed: [String]?) { self.saved = saved ?? [:]; self.seed = seed }

    public func order(_ display: String) -> TileOrder { TileOrder(saved: saved[display] ?? seed) }
    /// True if an app got its first place on this display.
    public mutating func learn(_ fullScreen: [String], on display: String) -> Bool {
        var o = order(display)
        guard o.learn(fullScreen) else { return false }
        saved[display] = o.saved
        return true
    }
    public mutating func placePair(_ pair: String, at target: String, on display: String) {
        var o = order(display)
        o.placePair(pair, at: target)
        saved[display] = o.saved
    }
    public mutating func reorder(visible: [String], on display: String) {
        var o = order(display)
        o.reorder(visible: visible)
        saved[display] = o.saved
    }
}

/// Names for the groups of the overview. Two displays of the same model get a number.
public enum DisplayNames {
    public static func unique(_ names: [String]) -> [String] {
        var seen: [String: Int] = [:]
        return names.map { n in
            guard names.filter({ $0 == n }).count > 1 else { return n }
            seen[n, default: 0] += 1
            return "\(n) (\(seen[n]!))"
        }
    }
}
