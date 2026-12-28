import Testing
@testable import SwoopbarCore

@Suite struct SpaceHistoryTests {
    /// Two displays that behave like macOS: when the Space that shows goes away, the first one of the display shows.
    private struct Mac {
        var spaces: [String: [Int]], current: [String: Int], history = SpaceHistory(), time = 0.0
        var all: [DisplaySpaces] { spaces.keys.sorted().map { d in DisplaySpaces(display: d, current: current[d], spaces: spaces[d]!.map { Space(id: $0, kind: $0 < 10 ? .desktop : .fullScreen, pids: []) }) } }
        init(_ spaces: [String: [Int]], showing: [String: Int]) { self.spaces = spaces; current = showing; note() }
        mutating func note(after s: Double = 5) { time += s; history.note(all, at: time) }
        mutating func jump(_ s: Int, on d: String, after t: Double = 5) { current[d] = s; note(after: t) }
        /// As the app does it: first the display goes to its goal, then the Space leaves and shows on the other display.
        mutating func move(_ s: Int, from a: String, to b: String) {
            if let goal = history.goal(leaving: s, on: a, in: all) { current[a] = goal }
            remove(s, from: a)
            spaces[b]!.append(s); current[b] = s
            note()
        }
        mutating func end(_ s: Int, on d: String) {
            let goal = history.goal(leaving: s, on: d, in: all)
            remove(s, from: d)
            if let goal { current[d] = goal }
            note()
        }
        private mutating func remove(_ s: Int, from d: String) { spaces[d]!.removeAll { $0 == s }; if current[d] == s { current[d] = spaces[d]!.first } }
    }
    private let chat = 11, whatsApp = 12, code = 13, claude = 14, mail = 15
    /// The big display and the small one, as on 28 December 2026.
    private func mac() -> Mac { Mac(["big": [1, claude, mail, whatsApp, code], "small": [2, chat]], showing: ["big": code, "small": chat]) }

    @Test func whatsAppThereAndBackLeavesTheChatShowing() {
        var m = mac()
        m.move(whatsApp, from: "big", to: "small")
        #expect(m.current == ["big": code, "small": whatsApp])          // it did not show, so the big display stays as it is
        m.move(whatsApp, from: "small", to: "big")
        #expect(m.current == ["big": whatsApp, "small": chat])
        // And once more.
        m.move(whatsApp, from: "big", to: "small")
        #expect(m.current == ["big": code, "small": whatsApp])
        m.move(whatsApp, from: "small", to: "big")
        #expect(m.current == ["big": whatsApp, "small": chat])
    }
    @Test func aSpaceThatDoesNotShowLeavesNothingChanged() {
        var m = mac()
        m.jump(claude, on: "big")
        #expect(m.history.goal(leaving: whatsApp, on: "big", in: m.all) == nil)
        m.end(code, on: "big")
        #expect(m.current == ["big": claude, "small": chat])
    }
    @Test func itSkipsWhatIsGone() {
        var m = mac()
        m.jump(mail, on: "big"); m.jump(claude, on: "big"); m.jump(whatsApp, on: "big")
        m.end(claude, on: "big")
        m.end(whatsApp, on: "big"); #expect(m.current["big"] == mail)
        m.end(mail, on: "big"); #expect(m.current["big"] == code)
        m.end(code, on: "big"); #expect(m.current["big"] == 1)          // nothing left that it knows: macOS decides
    }
    @Test func twoMovedOneAfterTheOther() {
        var m = mac()
        m.move(whatsApp, from: "big", to: "small"); m.move(code, from: "big", to: "small")
        #expect(m.current["small"] == code)
        m.move(code, from: "small", to: "big"); #expect(m.current == ["big": code, "small": whatsApp])
        m.move(whatsApp, from: "small", to: "big"); #expect(m.current == ["big": whatsApp, "small": chat])
    }
    @Test func eachDisplayHasItsOwn() {
        var m = mac()
        m.move(chat, from: "small", to: "big")
        #expect(m.current == ["big": chat, "small": 2])
        // It is back on the small one, but in the list of the big display now: the code that showed there comes next.
        m.end(chat, on: "big"); #expect(m.current["big"] == code)
        #expect(m.history.before(2, on: "small", in: m.all) == nil && m.history.before(2, on: "none", in: m.all) == nil)
    }
    @Test func whatIsOnlyPassedDoesNotCount() {
        var m = mac()
        m.jump(mail, on: "big"); m.jump(claude, on: "big", after: 0.05); m.jump(whatsApp, on: "big", after: 0.05)
        // The mail and Claude showed for 0.05 s each.
        #expect(m.history.before(whatsApp, on: "big", in: m.all) == code)
        // Away and back within a moment is no change at all.
        m.jump(1, on: "big"); m.jump(whatsApp, on: "big", after: 0.1)
        #expect(m.history.before(whatsApp, on: "big", in: m.all) == code)
    }
}
