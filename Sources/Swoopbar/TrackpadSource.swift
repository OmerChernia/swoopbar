import AppKit
import SwoopbarCore

/// Something that can hold the strip: the thumb button, the trackpad, later perhaps a key. Main thread only.
protocol InputSource: AnyObject {
    var onEvent: (InputEvent) -> Void { get set }
    func start()
    func stop()
    /// Forget a hold that the app itself gave up on.
    func endHold()
}
extension ThumbButtonSource: InputSource {}

/// Reads touches through the private MultitouchSupport framework, looked up at run time. It only listens: macOS gets every touch as before.
/// Positions are used at once and never logged or kept.
final class TrackpadSource: InputSource {
    private typealias Device = UnsafeMutableRawPointer
    private typealias Callback = @convention(c) (Device?, UnsafeRawPointer?, Int32, Double, Int32) -> Int32
    private typealias CreateList = @convention(c) () -> Unmanaged<CFArray>?
    private typealias Register = @convention(c) (Device, Callback) -> Void
    private typealias Start = @convention(c) (Device, Int32) -> Int32
    private typealias Stop = @convention(c) (Device) -> Int32
    private typealias Surface = @convention(c) (Device, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Int32
    private struct Library {
        let list: CreateList, register: Register, unregister: Register, start: Start, stop: Stop, surface: Surface
        init?() {
            guard let h = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY) else { return nil }
            func f<T>(_ name: String, _ type: T.Type) -> T? { dlsym(h, name).map { unsafeBitCast($0, to: type) } }
            guard let list = f("MTDeviceCreateList", CreateList.self), let register = f("MTRegisterContactFrameCallback", Register.self),
                  let unregister = f("MTUnregisterContactFrameCallback", Register.self), let start = f("MTDeviceStart", Start.self),
                  let stop = f("MTDeviceStop", Stop.self), let surface = f("MTDeviceGetSensorSurfaceDimensions", Surface.self) else { return nil }
            self.list = list; self.register = register; self.unregister = unregister; self.start = start; self.stop = stop; self.surface = surface
        }
    }

    var onEvent: (InputEvent) -> Void = { _ in }
    /// For a recording that the user agreed to.
    var onFrame: ((Int, [Touch], TimeInterval) -> Void)?
    private(set) var isOn = false
    var hasTrackpad: Bool { !devices.isEmpty }

    private let library = Library()
    private var held: CFArray?          // keeps the devices alive
    private var devices: [(device: Device, width: Double, height: Double)] = []
    private var gestures: [Int: TrackpadGesture] = [:]
    private var active: Int?            // the trackpad that holds the strip
    private var lastFrame: TimeInterval = 0
    private var timer: Timer?
    private var asleep = false
    private var ticks = 0
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    nonisolated(unsafe) private static weak var current: TrackpadSource?

    func start() {
        guard !isOn, library != nil else { return }
        isOn = true
        Self.current = self
        connect()
        // Notices a trackpad that comes or goes, and a hold whose frames have stopped.
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.check() }
        t.tolerance = 0.3
        RunLoop.main.add(t, forMode: .common)
        timer = t
        let c = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            c.addObserver(self, selector: #selector(pause), name: n, object: nil)
        }
        for n in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            c.addObserver(self, selector: #selector(resume), name: n, object: nil)
        }
    }
    func stop() {
        guard isOn else { return }
        isOn = false
        timer?.invalidate(); timer = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        disconnect()
    }
    func endHold() { if let active { gestures[active]?.endHold() }; active = nil }

    /// macOS moves between Spaces with three fingers as well, so both would answer.
    static var systemUsesThreeFingers: Bool {
        ["com.apple.AppleMultitouchTrackpad", "com.apple.driver.AppleBluetoothMultitouch.trackpad"].contains { domain in
            CFPreferencesAppSynchronize(domain as CFString)
            return ["TrackpadThreeFingerHorizSwipeGesture", "TrackpadThreeFingerDrag", "TrackpadThreeFingerTapGesture"].contains {
                (CFPreferencesCopyAppValue($0 as CFString, domain as CFString) as? Int ?? 0) != 0
            }
        }
    }

    @objc private func pause() { asleep = true; disconnect() }
    @objc private func resume() { asleep = false; if isOn { disconnect(); connect() } }

    /// Real trackpads only; the Touch Bar is a touch device too, 8 mm high.
    private func found() -> (CFArray, [(device: Device, width: Double, height: Double)])? {
        guard let library, let list = library.list()?.takeRetainedValue() else { return nil }
        let all = (0..<CFArrayGetCount(list)).compactMap { i -> (device: Device, width: Double, height: Double)? in
            guard let d = CFArrayGetValueAtIndex(list, i) else { return nil }
            var w: Int32 = 0, h: Int32 = 0
            let device = Device(mutating: d)
            guard library.surface(device, &w, &h) == 0, h > 3000 else { return nil }
            return (device, Double(w) / 100, Double(h) / 100)
        }
        return (list, all)
    }
    private func connect() {
        guard isOn, !asleep, let library, let (list, all) = found() else { return }
        held = list; devices = all
        for d in all { library.register(d.device, Self.callback); _ = library.start(d.device, 0) }
    }
    private func disconnect() {
        if let library { for d in devices { library.unregister(d.device, Self.callback); _ = library.stop(d.device) } }
        devices = []; held = nil
        cut()
    }
    private func cut() {
        let held = active != nil
        gestures = [:]; active = nil
        if held { onEvent(.cancelled) }
    }
    private func check() {
        guard isOn, !asleep else { return }
        if active != nil, now - lastFrame > 2 { cut() }
        ticks += 1
        if active == nil, ticks % 5 == 0, let (_, all) = found(), all.count != devices.count { disconnect(); connect() }
    }

    /// Runs on a thread of the framework. Copies the few numbers needed and returns; 0 leaves the touches to macOS.
    private static let callback: Callback = { device, data, count, _, _ in
        guard let device else { return 0 }
        var raw: [(Int, Float, Float, Float)] = []
        if let data {
            for i in 0..<Int(count) {
                let t = data + i * 96         // size of one contact, positions from 0 to 1
                let state = t.load(fromByteOffset: 20, as: Int32.self)
                guard state == 3 || state == 4 else { continue }        // on the surface, not hovering or lifting
                raw.append((Int(t.load(fromByteOffset: 16, as: Int32.self)), t.load(fromByteOffset: 32, as: Float.self),
                            t.load(fromByteOffset: 36, as: Float.self), t.load(fromByteOffset: 60, as: Float.self)))
            }
        }
        let key = Int(bitPattern: device), touches = raw
        DispatchQueue.main.async { TrackpadSource.current?.frame(key, touches) }
        return 0
    }
    private func frame(_ key: Int, _ raw: [(Int, Float, Float, Float)]) {
        guard isOn, let d = devices.first(where: { Int(bitPattern: $0.device) == key }) else { return }
        let time = now
        let touches = raw.map { Touch(id: $0.0, x: Double($0.1) * d.width, y: Double($0.2) * d.height, size: Double($0.3)) }
        onFrame?(devices.firstIndex { $0.device == d.device } ?? 0, touches, time)
        if active != nil, active != key { return }        // one trackpad at a time
        lastFrame = time
        var g = gestures[key] ?? TrackpadGesture()
        let events = g.frame(touches, at: time)
        gestures[key] = g
        for e in events {
            if e == .press { active = key } else if e == .release || e == .cancelled { active = nil }
            onEvent(e)
        }
    }
}
