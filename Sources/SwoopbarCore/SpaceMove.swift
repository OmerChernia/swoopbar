import CoreGraphics

/// A full-screen Space that goes to another display as a whole. macOS gives no answer to the request, so the lists of Spaces have to show it.
public enum SpaceMove {
    /// Where it goes in the list of the other display: after its left neighbour in the row, else before the right one, else at the end.
    public static func index(after left: Int?, before right: Int?, in spaces: [Int]) -> Int {
        if let i = left.flatMap(spaces.firstIndex) { return i + 1 }
        return right.flatMap(spaces.firstIndex) ?? spaces.count
    }
    /// On that display now, and on no other.
    public static func isThere(_ space: Int, on display: String, in now: [DisplaySpaces]) -> Bool {
        let holders = now.filter { d in d.spaces.contains { $0.id == space } }
        return holders.count == 1 && holders[0].display == display
    }
    /// All other Spaces are where they were, and each display shows one of its own.
    public static func othersKept(_ before: [DisplaySpaces], _ now: [DisplaySpaces], except: Set<Int>) -> Bool {
        func rest(_ all: [DisplaySpaces]) -> [String: [Int]] {
            Dictionary(all.map { d in (d.display, d.spaces.map(\.id).filter { !except.contains($0) }) }) { a, _ in a }
        }
        return rest(before) == rest(now) && now.allSatisfy { $0.currentSpace != nil }
    }
    /// The windows have the size of the new display: none reaches over its edge, and together they fill it if they filled the old one.
    public static func fits(_ before: [CGRect], on source: CGRect, _ now: [CGRect], on target: CGRect) -> Bool {
        guard now.count == before.count, !now.isEmpty else { return false }
        func share(_ w: [CGRect], _ d: CGRect) -> CGFloat { w.map { max(0, $0.intersection(d).width) }.reduce(0, +) / max(1, d.width) }
        return now.allSatisfy { target.insetBy(dx: -3, dy: -3).contains($0) } && (share(before, source) < 0.95 || share(now, target) >= 0.95)
    }
}
