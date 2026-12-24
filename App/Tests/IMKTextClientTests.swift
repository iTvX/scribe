import Foundation
import InputMethodKit
import Testing

/// What Scribe makes of InputMethodKit's answers.
@MainActor
@Suite struct IMKTextClientTests {
    let field = AuditTextInput()
    let controller = IMKInputController()

    @Test func onlyARangeMeansThatTextIsMarked() throws {
        let client = try #require(IMKTextClient(field, controller: controller))
        #expect(!client.hasMarkedText)
        field.marked = NSRange(location: 3, length: 1)
        #expect(client.hasMarkedText)
    }

    /// InputMethodKit puts another height in place of 0 into the rectangle.
    @Test func aCaretWithoutAHeightIsTold() throws {
        let client = try #require(IMKTextClient(field, controller: controller))
        #expect(client.caret(at: 4).rect == NSRect(x: 4, y: 0, width: 1, height: 12))
        #expect(client.caret(at: 0).hasHeight)
        field.caretAttributes = ["IMKLineHeight": 18]
        #expect(client.caret(at: 0).hasHeight)
        field.caretAttributes = ["IMKLineHeight": 0]
        #expect(!client.caret(at: 0).hasHeight)
    }
}
