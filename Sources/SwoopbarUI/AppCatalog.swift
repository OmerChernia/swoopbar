import AppKit
import SwoopbarCore

/// Names, icons and automatic colours of apps, kept in memory.
public final class AppCatalog {
    private struct Entry { let name: String; let icon: NSImage; let color: RGB }
    private var cache: [String: Entry] = [:]
    private static let names = [AppID.desktop: "Desktop"]
    public init() {}

    public static func url(for id: String) -> URL? {
        let real = id == AppID.desktop ? AppID.finder : id
        return NSRunningApplication.runningApplications(withBundleIdentifier: real).first?.bundleURL
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: real)
    }
    public func name(_ id: String) -> String { entry(id).name }
    public func icon(_ id: String) -> NSImage { entry(id).icon }
    public func automaticColor(_ id: String) -> RGB { entry(id).color }

    private func entry(_ id: String) -> Entry {
        if let e = cache[id] { return e }
        guard let url = Self.url(for: id) else {      // not cached: it may be installed later
            return Entry(name: Self.names[id] ?? id, icon: NSWorkspace.shared.icon(for: .applicationBundle), color: RGB(0.5, 0.5, 0.5))
        }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 256, height: 256)
        let marks = CharacterSet(charactersIn: "\u{200E}\u{200F}\u{202A}\u{202B}\u{202C}")
        let raw = NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.localizedName
            ?? FileManager.default.displayName(atPath: url.path)
        let name = Self.names[id] ?? raw.replacingOccurrences(of: ".app", with: "").trimmingCharacters(in: marks)
        let e = Entry(name: name, icon: icon, color: IconColor.dominant(rgba: Self.pixels(icon)))
        cache[id] = e
        return e
    }

    private static func pixels(_ image: NSImage) -> [UInt8] {
        let side = 32
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: side * 4, bitsPerPixel: 32),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return [] }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()
        guard let data = rep.bitmapData else { return [] }
        var out = Array(UnsafeBufferPointer(start: data, count: side * side * 4))
        for i in stride(from: 0, to: out.count, by: 4) where out[i + 3] > 0 && out[i + 3] < 255 {   // undo premultiplied alpha
            for k in 0..<3 { out[i + k] = UInt8(min(255, Int(out[i + k]) * 255 / Int(out[i + 3]))) }
        }
        return out
    }
}
