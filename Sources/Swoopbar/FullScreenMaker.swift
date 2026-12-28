import AppKit
import SwoopbarCore

/// Works on one window through Accessibility: full screen on and off, close, minimise. Waits for what really happened.
final class FullScreenMaker {
    enum Outcome: Equatable {
        case done(space: Int)
        case cannot              // the window has no full screen
        case failed(String)
        case cancelled
        case needsAnswer         // still open after its close button was pressed: the app probably asks something
    }
    enum Action { case leaveFullScreen, close, minimize }
    struct Target {
        let pid: pid_t
        let window: Int?                 // window server id
        let element: AXUIElement?        // when it was picked from the list
        var fullScreenSpace: Int? = nil  // where it is now, if it is full screen
    }
    private let spaces: SpaceReader
    private let instant: InstantSpaces
    private let wantsInstant: () -> Bool
    private let queue = DispatchQueue(label: "swoopbar.fullscreen", qos: .userInitiated)
    private(set) var isRunning = false
    /// The user did something else meanwhile. A window already on its way still finishes, but nothing moves the screen any more.
    private(set) var isCancelled = false
    /// Milliseconds from the start to each stage of `perform`, for the log.
    private(set) var stages = ""
    private var display: String?         // where the work began; it may take seconds, and the pointer may leave
    private var state: SpaceReader.Snapshot { spaces.snapshot(display: display) }
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    init(spaces: SpaceReader, instant: InstantSpaces, wantsInstant: @escaping () -> Bool) {
        self.spaces = spaces; self.instant = instant; self.wantsInstant = wantsInstant
    }
    func cancel() { isCancelled = true; cancels += 1 }
    /// Work of several steps compares it, because each step starts afresh.
    private(set) var cancels = 0

    /// `display` is where the window is; the one under the pointer if it is not named.
    @MainActor func make(_ t: Target, on display: String? = nil) async -> Outcome {
        isRunning = true; isCancelled = false
        self.display = display ?? NSScreen.underCursor?.uuid
        defer { isRunning = false }
        guard let app = NSRunningApplication(processIdentifier: t.pid) else { return .failed("app gone") }
        let start = state
        let old = Set(start.all.flatMap(\.spaces).map(\.id))
        func giveUp(_ o: Outcome) async -> Outcome { await goBack(to: start, o) }

        // A window that cannot do it is refused before anything moves, if Accessibility shows it from here.
        var element = await find(t)
        if let element, await !canBeFullScreen(element) { return .cannot }
        if isCancelled { return .cancelled }

        let home = t.window.flatMap(spaces.space(ofWindow:)).flatMap { start.desktopIDs.contains($0) ? $0 : nil } ?? start.order.first(where: start.desktopIDs.contains)
        guard let home else { return .failed("no desktop") }
        let there = await reach(home, app)
        if isCancelled { return .cancelled }
        guard there else { return await giveUp(.failed("desktop not reached")) }
        if app.isHidden { app.unhide() }
        let limit = now + 0.8
        while element == nil, now < limit { element = await find(t); if element == nil { await pause(0.05) } }
        guard let element else { return await giveUp(.failed("window not found")) }
        guard await canBeFullScreen(element) else { return await giveUp(.cannot) }
        if await ax({ WindowRaiser.value(element, kAXMinimizedAttribute) as? Bool }) == true {
            await ax { _ = AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse) }
            await pause(0.5)
        }
        if isCancelled { return .cancelled }

        let error = await ax { AXUIElementSetAttributeValue(element, "AXFullScreen" as CFString, kCFBooleanTrue) }
        // Some apps answer late although they obey, so only the new Space counts.
        var made: Int?
        _ = await wait(error == .success ? 4 : 1.5) {
            made = self.state.all.flatMap(\.spaces).first { $0.kind == .fullScreen && !old.contains($0.id) && $0.pids.contains(t.pid) }?.id
            return made != nil
        }
        guard let made else { return await giveUp(.failed("no new Space, answer \(error.rawValue)")) }
        return .done(space: made)
    }

    @MainActor func perform(_ action: Action, _ t: Target, on display: String? = nil) async -> Outcome {
        isRunning = true; isCancelled = false
        self.display = display ?? NSScreen.underCursor?.uuid
        let began = now
        stages = ""
        func stage(_ s: String) { stages += " \(s)=\(Int((now - began) * 1000))" }
        defer { isRunning = false }
        guard let app = NSRunningApplication(processIdentifier: t.pid) else { return .failed("app gone") }
        guard let window = t.window ?? t.element.flatMap(Self.number) else { return .failed("no window") }
        let start = state
        var found = t.element
        if found == nil {
            guard let space = t.fullScreenSpace ?? spaces.space(ofWindow: window) ?? start.order.first(where: start.desktopIDs.contains) else { return .failed("no Space") }
            let there = await reach(space, app)
            if isCancelled { return .cancelled }
            guard there else { return await goBack(to: start, .failed("Space not reached")) }
            stage("arrived")
            let limit = now + 0.8
            repeat { found = await find(t, fullScreen: true); if found == nil { await pause(0.05) } } while found == nil && now < limit
        }
        guard let element = found else { return await goBack(to: start, .failed("window not found")) }
        stage("window")
        if isCancelled { return .cancelled }

        switch action {
        case .close:
            // The red button, nothing stronger. An app with unsaved changes may ask, and then it decides.
            guard let button = await ax({ Self.closeButton(element) }) else { return await goBack(to: start, .cannot) }
            await ax { _ = AXUIElementPerformAction(button, kAXPressAction as CFString) }
            return await wait(t.fullScreenSpace == nil ? 1.5 : 3) { !self.isOpen(window) } ? .done(space: 0) : .needsAnswer
        case .leaveFullScreen:
            let o = await leave(element, window)
            stage("left")
            if case .done = o { return o }
            return await goBack(to: start, o)
        case .minimize:
            if t.fullScreenSpace != nil {
                let o = await leave(element, window)
                guard case .done = o else { return await goBack(to: start, o) }
                await pause(0.3)
            }
            guard await canSet(element, kAXMinimizedAttribute) else { return .cannot }
            await ax { _ = AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanTrue) }
            let limit = now + 1.5
            while now < limit {
                if await ax({ WindowRaiser.value(element, kAXMinimizedAttribute) as? Bool }) == true { return .done(space: 0) }
                await pause(0.05)
            }
            return .failed("not minimised")
        }
    }
    @MainActor private func leave(_ element: AXUIElement, _ window: Int) async -> Outcome {
        guard await canSet(element, "AXFullScreen") else { return .cannot }
        await ax { _ = AXUIElementSetAttributeValue(element, "AXFullScreen" as CFString, kCFBooleanFalse) }
        var desktop: Int?
        _ = await wait(4) {
            let s = self.state
            guard !s.all.flatMap(\.spaces).contains(where: { $0.windows.contains { $0.id == window } }),
                  let now = self.spaces.space(ofWindow: window), s.desktopsAnywhere.contains(now) else { return false }
            desktop = now
            return true
        }
        guard let desktop else { return .failed("still full screen") }
        _ = await wait(1.5) { self.state.current?.id == desktop }
        return .done(space: desktop)
    }
    private func isOpen(_ window: Int) -> Bool {
        let s = state
        return s.all.flatMap(\.spaces).contains { $0.windows.contains { $0.id == window } } || spaces.desktopWindows(s).contains { $0.id == window }
    }
    @MainActor func reach(_ space: Int, _ app: NSRunningApplication, on display: String) async -> Bool {
        self.display = display
        return await reach(space, app)
    }
    @MainActor func reach(_ space: Int, _ app: NSRunningApplication) async -> Bool {
        if state.current?.id == space { return true }
        if await go(space) { return true }
        if isCancelled { return false }
        app.activate(options: [])
        return await wait(1.3) { self.state.current?.id == space }
    }
    @MainActor private func goBack(to start: SpaceReader.Snapshot, _ o: Outcome) async -> Outcome {
        if !isCancelled, let home = start.current?.id, state.current?.id != home { _ = await go(home) }
        return o
    }

    /// macOS shows the new Space by itself; if it did not, go there. Then the app gets the keyboard.
    @MainActor func finish(on space: Int, pid: pid_t, display: String? = nil) async {
        if let display { self.display = display }
        let there = await wait(1.5) { self.state.current?.id == space || self.isCancelled }
        if isCancelled { return }
        if !there { _ = await go(space) }
        if !isCancelled { NSRunningApplication(processIdentifier: pid)?.activate(options: []) }
    }

    @MainActor func go(_ space: Int, on display: String) async -> Bool {
        self.display = display
        return await go(space)
    }
    /// Whether `go` can work at all.
    var canGo: Bool { wantsInstant() && InstantSpaces.isAllowed }
    @MainActor private func go(_ space: Int) async -> Bool {
        guard canGo else { return false }
        let giveBack = NSScreen.lendPointer(to: display)
        if giveBack != nil { await pause(0.03) }        // so that the Dock knows where the pointer is
        defer { giveBack?() }
        return await withCheckedContinuation { c in instant.go(to: space, on: display) { ok, _ in c.resume(returning: ok) } }
    }
    @MainActor func pause(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
    @MainActor func wait(_ seconds: Double, _ done: () -> Bool) async -> Bool {
        let end = now + seconds
        while now < end { if done() { return true }; await pause(0.04) }
        return done()
    }

    // MARK: Accessibility, off the main thread because an app may be slow to answer

    func ax<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { c in queue.async { c.resume(returning: work()) } }
    }
    private func canBeFullScreen(_ e: AXUIElement) async -> Bool { await canSet(e, "AXFullScreen") }
    func canSet(_ e: AXUIElement, _ attribute: String) async -> Bool {
        await ax {
            var can = DarwinBoolean(false)
            return AXUIElementIsAttributeSettable(e, attribute as CFString, &can) == .success && can.boolValue
        }
    }
    private static func closeButton(_ e: AXUIElement) -> AXUIElement? {
        guard let v = WindowRaiser.value(e, kAXCloseButtonAttribute), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        let button = v as! AXUIElement
        return WindowRaiser.value(button, kAXEnabledAttribute) as? Bool == false ? nil : button
    }
    private func find(_ t: Target, fullScreen: Bool = false) async -> AXUIElement? {
        if let e = t.element { return e }
        return await ax { Self.windows(t.pid, fullScreen: fullScreen).first { t.window == nil || Self.number($0) == t.window } }
    }
    /// Windows that Accessibility lists now, front to back; full-screen ones only if asked for.
    static func windows(_ pid: pid_t, fullScreen: Bool = false) -> [AXUIElement] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.7)
        let list = WindowRaiser.value(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
        list.forEach { AXUIElementSetMessagingTimeout($0, 0.7) }
        return fullScreen ? list : list.filter { WindowRaiser.value($0, "AXFullScreen") as? Bool != true }
    }
    private typealias GetWindow = @convention(c) (AXUIElement, UnsafeMutablePointer<UInt32>) -> AXError
    private static let getWindow = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow").map { unsafeBitCast($0, to: GetWindow.self) }
    static func number(_ e: AXUIElement) -> Int? {
        var n: UInt32 = 0
        return getWindow?(e, &n) == .success ? Int(n) : nil
    }
}
