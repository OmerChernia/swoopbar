// Runs the gesture code on a recording made with `Swoopbar --record-touches <file>`, and says what each contact became.
import Foundation
import SwoopbarCore

guard CommandLine.arguments.count > 1, let text = try? String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8) else {
    print("usage: ReplayTouches <file>"); exit(2)
}
let frames: [(time: Double, touches: [Touch])] = text.split(separator: "\n").compactMap { line in
    let parts = line.split(separator: " ")
    guard let t = parts.first.flatMap({ Double($0) }) else { return nil }
    return (t, parts.dropFirst().compactMap { p in
        let n = p.split(separator: ",").compactMap { Double($0) }
        return n.count == 4 ? Touch(id: Int(n[0]), x: n[1], y: n[2], size: n[3]) : nil
    })
}
var gesture = TrackpadGesture(), hold: HoldSession?, results: [String] = [], totals: [String: Int] = [:]
var first: Double?, three: Double?, most = 0, begin: (x: Double, y: Double)?, end = (x: 0.0, y: 0.0), farthest = 0.0
func finish(_ time: Double) {
    guard let start = first else { return }
    let result = results.isEmpty ? "nothing" : results.joined(separator: " + ")
    let what = "\(most) fingers: \(result)"
    totals[what, default: 0] += 1
    let landing = three.map { String(format: "%3.0f ms", ($0 - start) * 1000) } ?? "   -"
    print(String(format: "%6.2f  %4.0f ms  third finger after %@  moved %6.1f, %5.1f mm (most %.1f)  ", start, (time - start) * 1000, landing, end.x, end.y, farthest) + what)
    first = nil; three = nil; most = 0; begin = nil; end = (0, 0); farthest = 0; results = []
}
for f in frames {
    if !f.touches.isEmpty {
        if first == nil { first = f.time }
        if f.touches.count > most { most = f.touches.count; begin = nil; farthest = 0 }       // measured from the first frame with all fingers
        if f.touches.count >= 3, three == nil { three = f.time }
        if f.touches.count == most {
            let n = Double(most), c = (x: f.touches.reduce(0) { $0 + $1.x } / n, y: f.touches.reduce(0) { $0 + $1.y } / n)
            if begin == nil { begin = c }
            end = (c.x - begin!.x, c.y - begin!.y); farthest = max(farthest, hypot(end.x, end.y))
        }
    }
    for e in gesture.frame(f.touches, at: f.time) {
        switch e {
        case .press: hold = HoldSession(count: 21, start: 10, units: StripSelection.unitsPerApp(sensitivity: 4), at: f.time)
        case .move(let dx, _): hold?.move(dx: dx)
        case .release:
            if let h = hold {
                switch h.release(at: f.time) {
                case .jump(let i): results.append("\(abs(i - 10)) \(i > 10 ? "right" : "left")")
                case .stay: results.append("stay")
                case .click: results.append("click")
                }
            }
            hold = nil
        case .tap: results.append("tap")
        case .cancelled: results.append("cancelled"); hold = nil
        }
    }
    if f.touches.isEmpty { finish(f.time) }
}
finish(frames.last?.time ?? 0)
print("\nTotals")
for (k, v) in totals.sorted(by: { $0.key < $1.key }) { print(String(format: "%3d  ", v) + k) }
