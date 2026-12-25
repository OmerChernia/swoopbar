import AppKit

/// The menu bar picture: a swoop landing on the middle of three tiles. A template, so macOS picks its colour.
public enum MenuBarIcon {
    /// Drawn on a grid of 36 units, y down.
    public static func image(size: CGFloat = 18) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
            let scale = NSAffineTransform()
            scale.scale(by: size / 36)
            scale.concat()
            NSColor.black.setFill()
            tile(2, 17, 10, 25, radius: 2.4)
            tile(26, 17, 34, 25, radius: 2.4)
            tile(12.2, 15, 23.8, 27, radius: 3.2)
            swoop().fill()
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func tile(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat, radius: CGFloat) {
        NSBezierPath(roundedRect: NSRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0), xRadius: radius, yRadius: radius).fill()
    }

    /// Circles along a curve, growing towards the tile. All turn the same way, so they fill as one shape.
    private static func swoop() -> NSBezierPath {
        let p = [CGPoint(x: 3, y: 4.5), CGPoint(x: 10, y: 4.5), CGPoint(x: 17, y: 5), CGPoint(x: 18, y: 11.2)]
        let path = NSBezierPath()
        path.windingRule = .nonZero
        let steps = 120
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps), u = 1 - t
            let w = [u * u * u, 3 * u * u * t, 3 * u * t * t, t * t * t]
            let x = zip(w, p).reduce(0) { $0 + $1.0 * $1.1.x }, y = zip(w, p).reduce(0) { $0 + $1.0 * $1.1.y }
            let r = 1.1 + 0.6 * t
            path.appendOval(in: NSRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
        }
        return path
    }
}
