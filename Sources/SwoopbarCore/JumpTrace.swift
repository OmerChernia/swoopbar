import Foundation

/// Remembers when Spaces came from another display, as they do when one is unplugged. Only for the log.
public struct SpaceOrigins {
    private var places: [Int: String] = [:]
    private var moves: [Int: TimeInterval] = [:]
    public init() {}
    public mutating func note(_ all: [DisplaySpaces], at time: TimeInterval) {
        var now: [Int: String] = [:]
        for d in all { for s in d.spaces { now[s.id] = d.display } }
        for (id, place) in now { if let old = places[id], old != place { moves[id] = time } }
        moves = moves.filter { now[$0.key] != nil }
        places = now
    }
    /// Seconds since the Space came from another display, nil if it did not.
    public func movedAgo(_ space: Int, at time: TimeInterval) -> TimeInterval? { moves[space].map { time - $0 } }
}

/// Goes on looking after a burst was given up, to tell swipes that were slow from swipes that did nothing. Only for the log.
public struct LateWatch {
    public static let limit: TimeInterval = 4
    private let target: Int, startedAt: TimeInterval
    public init(target: Int, startedAt: TimeInterval) { self.target = target; self.startedAt = startedAt }
    /// nil while there is nothing to say yet; the watch is over once there is.
    public func check(current: Int?, at time: TimeInterval) -> String? {
        let ms = Int(((time - startedAt) * 1000).rounded())
        if current == target { return "Space \(target) came late, \(ms) ms after the swipes" }
        return time - startedAt >= Self.limit ? "Space \(target) never came, still at \(current ?? 0) after \(ms) ms" : nil
    }
}
