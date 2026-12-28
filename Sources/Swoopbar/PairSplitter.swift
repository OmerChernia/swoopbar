import AppKit
import SwoopbarCore

/// The steps of `PairMaker` on real windows, through Accessibility.
@MainActor final class PairSplitter: PairWorld {
    private let maker: FullScreenMaker, spaces: SpaceReader, display: String?, pair: [PairWindow]
    private let startCancels: Int
    /// Milliseconds to each stage, for the log.
    private(set) var stages = ""
    private let began = ProcessInfo.processInfo.systemUptime

    init(maker: FullScreenMaker, spaces: SpaceReader, display: String?, pair: [PairWindow]) {
        self.pair = pair
        self.maker = maker; self.spaces = spaces; self.display = display
        startCancels = maker.cancels
    }
    private var state: SpaceReader.Snapshot { spaces.snapshot(display: display) }
    private func stage(_ s: String) { stages += " \(s)=\(Int((ProcessInfo.processInfo.systemUptime - began) * 1000))" }
    private func place(_ w: PairWindow) -> Space? { state.all.flatMap(\.spaces).first { $0.kind == .fullScreen && $0.windows.contains { $0.id == w.id } } }

    var isStopped: Bool { maker.cancels != startCancels }
    func isFullScreen(_ w: PairWindow) -> Bool { place(w) != nil }
    func together(_ a: PairWindow, _ b: PairWindow) -> Int? { place(a).flatMap { s in s.windows.contains { $0.id == b.id } ? s.id : nil } }
    func fillsScreen(_ w: PairWindow) -> Bool {
        guard let b = (CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(w.id)) as? [[String: Any]])?.first?[kCGWindowBounds as String] as? [String: Double],
              let width = b["Width"], let screen = NSScreen.with(uuid: display ?? "") ?? .underCursor else { return true }        // not known: leave it alone
        return width > screen.frame.width * 0.9
    }
    func leave(_ w: PairWindow) async -> Bool {
        let o = await maker.perform(.leaveFullScreen, .init(pid: w.pid, window: w.id, element: nil, fullScreenSpace: place(w)?.id), on: display)
        stage("left")
        guard case .done = o else { return false }
        await maker.pause(0.35)          // macOS still moves things
        // The other one grows to the whole screen by itself, some apps later than others. Taking it out and back in costs far more.
        let other = pair.filter { $0 != w && isFullScreen($0) }
        if !other.isEmpty { _ = await maker.wait(0.9) { other.allSatisfy(self.fillsScreen) }; stage("grown(\(other.allSatisfy(fillsScreen)))") }
        return true
    }
    func enter(_ w: PairWindow) async -> Bool {
        let o = await maker.make(.init(pid: w.pid, window: w.id, element: nil), on: display)
        stage("full")
        guard case .done(let space) = o else { return false }
        _ = await maker.wait(1.5) { self.state.current?.id == space }
        await maker.pause(0.35)
        return true
    }
}
