import AppKit
import ScreenCaptureKit
import SwoopbarCore
import SwoopbarUI

/// A tile's picture. The same app may have a window on each display, and a pair has a picture of each app.
struct PictureKey: Hashable {
    let display, tile: String
    var app: String? = nil
    var owner: String { app ?? tile }
}

/// Small still pictures of windows for the tiles. In memory only: never written to disk, no sound, no video. The log gets counts only.
/// Does nothing until the user chose the picture view and macOS allows Screen Recording.
final class WindowPictures {
    var isOn = false { didSet { if !isOn { generation += 1; pictures = [:]; takenAt = [:] } } }
    /// A tile has a new picture.
    var onChange: (PictureKey) -> Void = { _ in }
    var log: (String) -> Void = { _ in }
    static var isAllowed: Bool { CGPreflightScreenCaptureAccess() }
    /// macOS asks the user, once. After that the switch is in System Settings.
    static func askPermission() { _ = CGRequestScreenCaptureAccess() }

    private typealias Connection = @convention(c) () -> Int32
    private typealias Capture = @convention(c) (Int32, UnsafePointer<UInt32>, Int32, UInt32) -> Unmanaged<CFArray>?
    /// The window server's own picture of a window. Unlike ScreenCaptureKit it is meant to work for windows on other Spaces too.
    private static let serverCapture: ((UInt32) -> CGImage?)? = {
        guard let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let c = dlsym(h, "SLSMainConnectionID"), let f = dlsym(h, "SLSHWCaptureWindowList") else { return nil }
        let connection = unsafeBitCast(c, to: Connection.self)(), capture = unsafeBitCast(f, to: Capture.self)
        return { id in
            var id = id
            let options: UInt32 = 1 << 11 | 1 << 9        // whole window whatever is visible, at normal resolution
            return (capture(connection, &id, 1, options)?.takeRetainedValue() as? [CGImage])?.first
        }
    }()

    private var pictures: [PictureKey: NSImage] = [:]          // main thread only, like all below
    private var takenAt: [PictureKey: TimeInterval] = [:]
    private var generation = 0
    private var wasAllowed: Bool?
    private let queue = DispatchQueue(label: "swoopbar.pictures", qos: .utility)
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// Until a tile has a picture of its own, that of the same app from before it joined or left a pair.
    func picture(_ id: PictureKey) -> NSImage? { isOn ? pictures[id] ?? pictures.first { $0.key.display == id.display && $0.key.owner == id.owner }?.value : nil }

    /// Whether pictures may be taken now. Logs the permission when it is first read and when it changes.
    private func isReady() -> Bool {
        guard isOn else { return false }
        let allowed = Self.isAllowed
        if allowed != wasAllowed { wasAllowed = allowed; log("pictures: screen recording \(allowed ? "allowed" : "NOT allowed")") }
        return allowed
    }

    /// Before a jump: nothing may compete with it.
    func pause() { generation += 1 }

    /// Takes new pictures in the background, one after another. `windows` has one window for each tile; pictures of other tiles go away.
    func refresh(_ windows: [(id: PictureKey, window: Int)], displays: [String], atMostEvery seconds: TimeInterval = 2) {
        guard isReady() else { return }
        let alive = Set(windows.map(\.id) + displays.map { PictureKey(display: $0, tile: AppID.desktop) })
        for id in alive where pictures[id] == nil { pictures[id] = picture(id) }
        pictures = pictures.filter { alive.contains($0.key) }
        generation += 1
        let g = generation
        let due = windows.filter { now - (takenAt[$0.id] ?? 0) >= seconds }
        guard !due.isEmpty else { return }
        var tally = PictureTally()          // used on the queue only
        for (id, window) in due {
            queue.async { [weak self] in
                guard let self, DispatchQueue.main.sync(execute: { self.generation == g }) else { tally.add(.stopped); return }
                if let refusal = Self.refusal(window) { tally.add(refusal); return }
                guard let full = Self.serverCapture?(UInt32(window)), let small = Self.small(full) else { tally.add(.failed); return }
                tally.add(.taken)
                DispatchQueue.main.async { self.keep(small, for: id) }
            }
        }
        queue.async { [weak self] in
            let line = tally.summary
            DispatchQueue.main.async { self?.log("pictures: \(line)") }
        }
    }
    /// The desktop as it shows now, without our own panels.
    func refreshDesktop(_ screen: NSScreen?, _ display: String, stillThere: @escaping () -> Bool) {
        guard isReady(), let number = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return }
        Task { @MainActor [weak self] in
            guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
                  let source = content.displays.first(where: { $0.displayID == number }) else { self?.log("pictures: desktop failed, no content"); return }
            let own = content.applications.filter { $0.processID == getpid() }
            let c = SCStreamConfiguration()
            c.width = Self.pixels * source.width / max(1, source.height); c.height = Self.pixels
            c.showsCursor = false; c.capturesAudio = false
            guard let image = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: source, excludingApplications: own, exceptingWindows: []), configuration: c)
            else { self?.log("pictures: desktop failed"); return }
            guard let self, self.isOn, stillThere() else { self?.log("pictures: desktop stopped"); return }
            self.keep(image, for: PictureKey(display: display, tile: AppID.desktop))
            self.log("pictures: desktop taken")
        }
    }
    private func keep(_ image: CGImage, for id: PictureKey) {
        guard isOn else { return }
        pictures[id] = NSImage(cgImage: image, size: .zero)
        takenAt[id] = now
        onChange(id)
    }

    /// Why a window gets no picture, or nil. Windows that forbid being captured are left alone.
    private static func refusal(_ window: Int) -> PictureTally.Outcome? {
        let info = (CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(window)) as? [[String: Any]])?.first
        guard let info else { return .gone }
        return (info[kCGWindowSharingState as String] as? Int ?? 0) == 0 ? .forbidden : nil
    }
    /// Tile height on a Retina screen.
    private static let pixels = 320
    private static func small(_ i: CGImage) -> CGImage? {
        guard i.width > 1, i.height > 1 else { return nil }
        let h = min(pixels, i.height), w = max(1, i.width * h / i.height)
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.interpolationQuality = .high
        c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        return c.makeImage()
    }
}
