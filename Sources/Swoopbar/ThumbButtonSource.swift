import AppKit
import CoreBluetooth
import IOKit
import SwoopbarCore

/// Listens to Logitech's own BLE channel while Logi Options+ runs.
/// The only thing it writes is the notification switch; it never sends a command to the mouse.
/// Everything runs on the main queue.
final class ThumbButtonSource: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    enum State: Equatable { case starting, noPermission, bluetoothOff, searching, noOptions, listening }

    var onEvent: (InputEvent) -> Void = { _ in }
    var onState: (State) -> Void = { _ in }
    private(set) var state = State.starting { didSet { if state != oldValue { onState(state) } } }

    private static let service = CBUUID(string: "00010000-0000-1000-8000-011F2000046D")
    private static let characteristic = CBUUID(string: "00010001-0000-1000-8000-011F2000046D")
    private static let optionsAgent = "com.logi.cp-dev-mgr"

    private var central: CBCentralManager!
    private var mouse: CBPeripheral?
    private var subscribed = false
    private var attemptStarted: TimeInterval = 0
    private var parser = ThumbPacketParser()
    private var timer: Timer?
    private var asleep = false
    private var optionsPID: pid_t?
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private var isOn = false

    func start() {
        guard !isOn else { return }
        isOn = true
        optionsPID = Self.runningOptionsPID()
        central = CBCentralManager(delegate: self, queue: .main)
        let t = Timer(timeInterval: 3, repeats: true) { [weak self] _ in self?.check() }
        t.tolerance = 1
        RunLoop.main.add(t, forMode: .common)
        timer = t
        let c = NSWorkspace.shared.notificationCenter
        c.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        c.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        c.addObserver(self, selector: #selector(screenLeft), name: NSWorkspace.screensDidSleepNotification, object: nil)
        c.addObserver(self, selector: #selector(screenLeft), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
    }

    func stop() {
        guard isOn else { return }
        isOn = false
        timer?.invalidate(); timer = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        disconnect()
        central.delegate = nil
    }

    /// Forget a hold that the app itself gave up on.
    func endHold() { parser.endHold() }

    // MARK: Recovery

    private static func runningOptionsPID() -> pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: optionsAgent).first?.processIdentifier
    }

    /// Runs every few seconds: notices a lost mouse, a stuck attempt or a restarted Options+.
    private func check() {
        guard !asleep, central.state == .poweredOn else { return }
        let pid = Self.runningOptionsPID()
        if pid != optionsPID {
            optionsPID = pid
            disconnect()             // connect again, so that the subscription is fresh
        }
        if let mouse, subscribed, mouse.state == .connected { updateState(); return }
        if mouse != nil, now - attemptStarted < 10 { return }
        disconnect()
        connect()
        updateState()
    }

    private func updateState() {
        if CBCentralManager.authorization == .denied || CBCentralManager.authorization == .restricted { state = .noPermission; return }
        guard let central else { state = .starting; return }
        switch central.state {
        case .poweredOn: state = optionsPID == nil ? .noOptions : subscribed ? .listening : .searching
        case .poweredOff, .unsupported: state = .bluetoothOff
        case .unauthorized: state = .noPermission
        default: state = .starting
        }
    }

    private func cancelHold() { if parser.reset() { onEvent(.cancelled) } }

    /// Only a mouse that macOS has already connected is used, so nothing wakes or grabs it.
    private func connect() {
        let found = central.retrieveConnectedPeripherals(withServices: [Self.service])
        let known = Self.bluetoothDevices()
        let candidates = found.map { p in
            let d = known[p.identifier.uuidString.uppercased()]
            return ThumbMouse.Candidate(name: p.name ?? "", productID: d?.productID, isMouse: d?.isMouse)
        }
        guard let (i, model) = ThumbMouse.choose(candidates) else {
            tell(candidates.isEmpty ? "no Logitech device over Bluetooth" : "no supported mouse, product ids " + candidates.map { $0.productID.map(Self.hex) ?? "?" }.sorted().joined(separator: " "))
            return
        }
        tell("model \(model.rawValue), product id \(candidates[i].productID.map(Self.hex) ?? "?")")
        let p = found[i]
        toldButtons = []; toldSteps = []; pressedAt = nil
        mouse = p
        attemptStarted = now
        p.delegate = self
        central.connect(p)
    }

    /// For the log: model and button numbers only, never the name that the owner gave the mouse. Each line once in a row.
    var onNote: (String) -> Void = { _ in }
    private var lastNote = "", toldButtons: Set<Int> = []
    private func tell(_ note: String) { if note != lastNote { lastNote = note; onNote(note) } }
    /// How far a connection got, each step once per connection. Never what a packet holds.
    private var toldSteps: Set<String> = [], pressedAt: TimeInterval?, moved = false
    private func step(_ s: String) { if toldSteps.insert(s).inserted { onNote(s) } }
    private func follow(_ e: InputEvent) {
        switch e {
        case .press:
            pressedAt = now; moved = false
            step("thumb button \(parser.heldThumb.map(Self.hex) ?? "?") works")
        case .move: moved = true
        case .release:
            if let pressedAt, moved || now - pressedAt > 0.5 { step(moved ? "movement during a hold: yes" : "movement during a hold: none") }
            pressedAt = nil
        case .cancelled, .tap: pressedAt = nil
        }
    }
    private static func hex(_ n: Int) -> String { String(format: "%04x", n) }

    /// What macOS itself lists about Bluetooth devices, by the id that CoreBluetooth uses too. Nothing is asked of the devices.
    private static func bluetoothDevices() -> [String: (productID: Int, isMouse: Bool)] {
        var list: io_iterator_t = 0, found: [String: (productID: Int, isMouse: Bool)] = [:]
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOHIDDevice"), &list) == KERN_SUCCESS else { return [:] }
        defer { IOObjectRelease(list) }
        while case let device = IOIteratorNext(list), device != 0 {
            defer { IOObjectRelease(device) }
            func value(_ key: String) -> Any? { IORegistryEntryCreateCFProperty(device, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
            guard let id = value("PhysicalDeviceUniqueID") as? String, let product = value("ProductID") as? Int, value("VendorID") as? Int == 0x046D else { continue }
            // A mouse with extra buttons may list a keyboard first.
            let usages = value("DeviceUsagePairs") as? [[String: Any]] ?? []
            let isMouse = value("PrimaryUsagePage") as? Int == 1 && value("PrimaryUsage") as? Int == 2
                || usages.contains { $0["DeviceUsagePage"] as? Int == 1 && $0["DeviceUsage"] as? Int == 2 }
            found[id.uppercased()] = (product, isMouse || found[id.uppercased()]?.isMouse == true)
        }
        return found
    }

    private func disconnect() {
        cancelHold()
        subscribed = false
        guard let p = mouse else { return }
        mouse = nil
        p.delegate = nil
        if central.state == .poweredOn { central.cancelPeripheralConnection(p) }
    }

    @objc private func willSleep() { asleep = true; disconnect(); updateState() }
    @objc private func didWake() { asleep = false; updateState() }        // the timer reconnects
    @objc private func screenLeft() { cancelHold() }

    // MARK: CoreBluetooth

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        if c.state == .poweredOn { check() } else { cancelHold(); subscribed = false; mouse = nil }
        updateState()
    }
    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        guard p === mouse else { return }
        p.discoverServices([Self.service])
    }
    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) { lost(p) }
    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) { lost(p) }
    private func lost(_ p: CBPeripheral) {
        guard p === mouse else { return }
        cancelHold()
        mouse = nil; subscribed = false
        updateState()
    }
    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard p === mouse else { return }
        guard let s = p.services?.first(where: { $0.uuid == Self.service }) else { step("service missing"); return }
        step("service found")
        p.discoverCharacteristics([Self.characteristic], for: s)
    }
    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        guard p === mouse else { return }
        guard let c = s.characteristics?.first(where: { $0.properties.contains(.notify) }) else { step("no notifications offered"); return }
        p.setNotifyValue(true, for: c)
    }
    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        guard p === mouse else { return }
        subscribed = c.isNotifying
        step(subscribed ? "notifications on" : "notifications refused")
        if !subscribed { cancelHold() }
        updateState()
    }
    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard p === mouse, let v = c.value else { return }
        step("first data arrived")
        for e in parser.parse([UInt8](v), at: now) { follow(e); onEvent(e) }
        for id in parser.unknownControls where toldButtons.insert(id).inserted { onNote("unknown button \(Self.hex(id))") }
    }
}
