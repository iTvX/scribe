import Testing

/// Records what is done to it, in one log shared by every window.
@MainActor
private final class FakeWindow: ForwardableWindow {
    static var events: [String] = []

    let name: String
    let isVisible: Bool
    let canBecomeKey: Bool

    init(_ name: String, visible: Bool = true, canBecomeKey: Bool = true) {
        self.name = name
        isVisible = visible
        self.canBecomeKey = canBecomeKey
    }

    func orderFrontRegardless() { Self.events.append("front \(name)") }
    func makeKey() { Self.events.append("key \(name)") }
}

/// Activation and the real windows need a window server; these cover which
/// windows come forward and in what order.
@MainActor
@Suite(.serialized) struct UpdateWindowsTests {
    init() { FakeWindow.events = [] }

    @Test func onlySparklesWindowsOnScreenComeForward() {
        let update = FakeWindow("update")
        let hidden = FakeWindow("hidden", visible: false)
        // The candidate window and the menu bar item never take focus.
        let candidates = FakeWindow("candidates", canBecomeKey: false)
        #expect(UpdateWindows.shown(in: [hidden, candidates, update]).map(\.name) == ["update"])
    }

    @Test func theFirstWindowEndsInFrontAndKey() {
        UpdateWindows.orderFront([FakeWindow("alert"), FakeWindow("status")])
        #expect(FakeWindow.events == ["front status", "front alert", "key alert"])
    }

    @Test func nothingToBringForwardDoesNothing() {
        UpdateWindows.orderFront([FakeWindow]())
        #expect(FakeWindow.events.isEmpty)
    }
}
