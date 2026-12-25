import AppKit
import CoreBluetooth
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
        guard let p = found.first(where: { ($0.name ?? "").contains("MX Master") }) else { return }
        mouse = p
        attemptStarted = now
        p.delegate = self
        central.connect(p)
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
        guard p === mouse, let s = p.services?.first(where: { $0.uuid == Self.service }) else { return }
        p.discoverCharacteristics([Self.characteristic], for: s)
    }
    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        guard p === mouse, let c = s.characteristics?.first(where: { $0.properties.contains(.notify) }) else { return }
        p.setNotifyValue(true, for: c)
    }
    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        guard p === mouse else { return }
        subscribed = c.isNotifying
        if !subscribed { cancelHold() }
        updateState()
    }
    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard p === mouse, let v = c.value else { return }
        for e in parser.parse([UInt8](v), at: now) { onEvent(e) }
    }
}
