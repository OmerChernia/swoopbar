import Foundation

public struct RGB: Equatable, Codable {
    public var r, g, b: Double
    public init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }
    public init(hex: UInt32) {
        self.init(Double(hex >> 16 & 255) / 255, Double(hex >> 8 & 255) / 255, Double(hex & 255) / 255)
    }
}

public enum Palette: String, CaseIterable, Codable {
    case blue, purple, pink, red, orange, yellow, green, mint, cyan, indigo, gray

    public var rgb: RGB {
        switch self {
        case .blue: RGB(hex: 0x2F7CF6)
        case .purple: RGB(hex: 0xA95CF0)
        case .pink: RGB(hex: 0xEB5C9B)
        case .red: RGB(hex: 0xEC5548)
        case .orange: RGB(hex: 0xEE9A3A)
        case .yellow: RGB(hex: 0xF2CB3E)
        case .green: RGB(hex: 0x62C94A)
        case .mint: RGB(hex: 0x4FD3A7)
        case .cyan: RGB(hex: 0x32BEDD)
        case .indigo: RGB(hex: 0x5D6BEA)
        case .gray: RGB(hex: 0x8E949C)
        }
    }
    public var name: String {
        switch self {
        case .blue: "Blue"
        case .purple: "Purple"
        case .pink: "Pink"
        case .red: "Red"
        case .orange: "Orange"
        case .yellow: "Yellow"
        case .green: "Green"
        case .mint: "Mint"
        case .cyan: "Cyan"
        case .indigo: "Indigo"
        case .gray: "Grey"
        }
    }
}

public enum IconColor {
    /// The main colour of an icon from RGBA bytes (not premultiplied). Grey icons give grey.
    public static func dominant(rgba: [UInt8]) -> RGB {
        var bins = [(weight: Double, r: Double, g: Double, b: Double)](repeating: (0, 0, 0, 0), count: 12)
        var grey = (n: 0.0, sum: 0.0)
        for i in stride(from: 0, to: rgba.count - 3, by: 4) {
            let a = Double(rgba[i + 3]) / 255
            guard a > 0.3 else { continue }
            let r = Double(rgba[i]) / 255, g = Double(rgba[i + 1]) / 255, b = Double(rgba[i + 2]) / 255
            let hi = max(r, g, b), lo = min(r, g, b), c = hi - lo
            grey.n += a; grey.sum += a * (hi + lo) / 2
            guard c > 0.15 else { continue }
            var h = hi == r ? (g - b) / c : hi == g ? 2 + (b - r) / c : 4 + (r - g) / c
            if h < 0 { h += 6 }
            let k = Int((h * 2).rounded()) % 12, w = a * c
            bins[k].weight += w; bins[k].r += r * w; bins[k].g += g * w; bins[k].b += b * w
        }
        guard grey.n > 0 else { return RGB(0.5, 0.5, 0.5) }
        let best = bins.max { $0.weight < $1.weight }!
        guard best.weight / grey.n > 0.03 else {
            let v = min(0.6, max(0.35, grey.sum / grey.n))
            return RGB(v, v, v)
        }
        return RGB(best.r / best.weight, best.g / best.weight, best.b / best.weight)
    }
}

public enum TintStrength {
    /// Setting 0...1 to the opacity of the colour on a tile.
    public static func opacity(_ strength: Double) -> Double { min(1, max(0, strength)) * 0.75 }
}
