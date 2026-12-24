import AppKit
import InputMethodKit
import Testing

/// What Scribe makes of the answers that InputMethodKit gives for an app.
@MainActor
@Suite struct IMKTextClientTests {
    private let field = Field()
    let controller = IMKInputController()

    func client() throws -> IMKTextClient {
        try #require(IMKTextClient(field, controller: controller))
    }

    @Test func onlyARangeMeansThatTextIsMarked() throws {
        #expect(try !client().hasMarkedText)
        field.marked = NSRange(location: 3, length: 1)
        #expect(try client().hasMarkedText)
        field.marked = NSRange(location: 0, length: 0)
        #expect(try client().hasMarkedText)
    }

    /// InputMethodKit gives up after 2 seconds, with the same answer as when
    /// nothing is marked.
    @Test func anAppThatDidNotAnswerMayHaveMarkedText() throws {
        field.delay = 1.1
        #expect(try client().hasMarkedText)
    }

    @Test func theCaretComesWithWhatTheAppSaysAboutItsHeight() throws {
        let answer = try client().caret(at: 4)
        #expect(field.questions == [4])
        #expect(answer.rect == NSRect(x: 104, y: 200, width: 1, height: 12))
        #expect(answer.hasHeight)
        field.height = 0
        #expect(try !client().caret(at: 0).hasHeight)
        // One that says nothing about it is taken at its word.
        field.height = nil
        #expect(try client().caret(at: 0).hasHeight)
    }
}

/// A text field that answers as InputMethodKit's own client does.
private final class Field: NSObject, IMKTextInput {
    var marked = NSRange(location: NSNotFound, length: NSNotFound)
    var delay: TimeInterval = 0
    var height: Double? = 18
    var questions: [Int] = []

    func markedRange() -> NSRange {
        Thread.sleep(forTimeInterval: delay)
        return marked
    }

    func attributes(forCharacterIndex index: Int, lineHeightRectangle rect: UnsafeMutablePointer<NSRect>!) -> [AnyHashable: Any]! {
        questions.append(index)
        rect.pointee = NSRect(x: 100 + index, y: 200, width: 1, height: 12)
        return height.map { ["IMKLineHeight": $0] } ?? [:]
    }

    func insertText(_ string: Any!, replacementRange: NSRange) {}
    func setMarkedText(_ string: Any!, selectionRange: NSRange, replacementRange: NSRange) {}
    func selectedRange() -> NSRange { NSRange(location: 0, length: 0) }
    func attributedSubstring(from range: NSRange) -> NSAttributedString! { nil }
    func length() -> Int { 0 }
    func characterIndex(for point: NSPoint, tracking: IMKLocationToOffsetMappingMode, inMarkedRange: UnsafeMutablePointer<ObjCBool>!) -> Int { 0 }
    func validAttributesForMarkedText() -> [Any]! { [] }
    func overrideKeyboard(withKeyboardNamed name: String!) {}
    func selectMode(_ mode: String!) {}
    func supportsUnicode() -> Bool { true }
    func bundleIdentifier() -> String! { "example.field" }
    func windowLevel() -> CGWindowLevel { 0 }
    func supportsProperty(_ property: TSMDocumentPropertyTag) -> Bool { false }
    func uniqueClientIdentifierString() -> String! { "example.field" }
    func string(from range: NSRange, actualRange: NSRangePointer!) -> String! { nil }
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer!) -> NSRect { .zero }
}
