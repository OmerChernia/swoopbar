import Foundation

/// Turns summed horizontal movement into a selected tile.
public struct StripSelection: Equatable {
    public static let nudge = 20.0
    /// Sensitivity 1...9; 4 felt right in use, 70 units per app.
    public static func unitsPerApp(sensitivity: Int) -> Double { 110 - 10 * Double(min(9, max(1, sensitivity))) }

    public let count: Int
    public let start: Int
    public let units: Double
    public private(set) var sum = 0.0
    public private(set) var peak = 0.0

    public init(count: Int, start: Int, units: Double = 70) {
        self.count = max(1, count)
        self.start = min(max(0, start), max(1, count) - 1)
        self.units = max(1, units)
    }

    private var threshold: Double { min(Self.nudge, units) }

    public mutating func move(dx: Int) {
        // Allow half a tile past each end, so that turning back responds at once but does not jitter.
        let low = -(Double(start) * units + units / 2)
        let high = Double(count - 1 - start) * units + units / 2
        sum = min(high, max(low, sum + Double(dx)))
        peak = max(peak, abs(sum))
    }

    public var hasMoved: Bool { peak >= threshold }

    public var index: Int {
        guard abs(sum) >= threshold else { return start }
        let steps = max(1, Int(abs(sum) / units))
        return min(count - 1, max(0, start + (sum < 0 ? -steps : steps)))
    }
}
