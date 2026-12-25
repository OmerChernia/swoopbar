/// How a round of window pictures went. Counts only: no apps, no titles.
public struct PictureTally: Equatable {
    public enum Outcome: String, CaseIterable {
        case taken, failed
        case forbidden      // the window does not allow it
        case gone           // closed meanwhile
        case stopped        // a jump or a newer round came first
    }
    private var counts: [Outcome: Int] = [:]
    public init() {}
    public mutating func add(_ o: Outcome) { counts[o, default: 0] += 1 }
    public func count(_ o: Outcome) -> Int { counts[o] ?? 0 }
    public var isEmpty: Bool { counts.isEmpty }
    /// "5 taken, 1 failed". Taken is always there, the others only when they happened.
    public var summary: String {
        Outcome.allCases.filter { $0 == .taken || count($0) > 0 }.map { "\(count($0)) \($0.rawValue)" }.joined(separator: ", ")
    }
}
