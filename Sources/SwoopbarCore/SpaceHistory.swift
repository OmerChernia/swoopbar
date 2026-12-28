import Foundation

/// What each display showed, so that it can go back there when the Space that it shows goes away. macOS itself takes a neighbour or the desktop.
public struct SpaceHistory {
    /// A Space that showed for less was only passed on the way to another one.
    public static let passing: TimeInterval = 0.3
    static let limit = 30
    private var shown: [String: [(space: Int, since: TimeInterval)]] = [:]       // the newest last, each Space once
    public init() {}

    public mutating func note(_ all: [DisplaySpaces], at now: TimeInterval) {
        for d in all {
            guard let current = d.current else { continue }
            var list = shown[d.display] ?? []
            if list.last?.space == current { continue }
            if let last = list.last, now - last.since < Self.passing { list.removeLast() }
            // Passed on the way back to where it was: then that one never stopped showing.
            if list.last?.space == current { shown[d.display] = list; continue }
            list.removeAll { $0.space == current }
            list.append((current, now))
            shown[d.display] = Array(list.suffix(Self.limit))
        }
    }
    /// What the display showed most recently before `space` and still has. nil if nothing is known; then macOS decides.
    public func before(_ space: Int, on display: String, in all: [DisplaySpaces]) -> Int? {
        guard let there = all.first(where: { $0.display == display })?.spaces.map(\.id) else { return nil }
        return shown[display]?.last { $0.space != space && there.contains($0.space) }?.space
    }
    /// Where a display goes when `space` leaves it or ends: nowhere if it does not show that one.
    public func goal(leaving space: Int, on display: String, in all: [DisplaySpaces]) -> Int? {
        guard all.first(where: { $0.display == display })?.current == space else { return nil }
        return before(space, on: display, in: all)
    }
}
