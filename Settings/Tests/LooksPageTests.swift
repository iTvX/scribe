import AppKit
import ScribeConfig
import SwiftUI
import Testing

/// The page itself, in a window that is never shown.
@MainActor @Suite(.serialized) struct LooksPageTests {
    private let model: LooksModel
    private let window: NSWindow
    private let host: NSView

    init() throws {
        _ = NSApplication.shared
        model = try LooksFixture(.maxScribe).model()
        window = NSWindow(contentRect: .init(x: -20000, y: -20000, width: 832, height: 760), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        host = NSHostingView(rootView: LooksView(model: model))
        window.contentView = host
    }

    private func settle() async throws {
        for _ in 0..<12 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func views<View: NSView>(_ type: View.Type) -> [View] {
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        return all(host).compactMap { $0 as? View }
    }

    /// Where the first field, 候选字号, is in the window.
    private func fieldPosition() throws -> CGFloat {
        let field = try #require(views(NSTextField.self).first { $0.isEditable })
        return field.convert(field.bounds, to: nil).midY
    }

    @Test func theEditedRowStaysWhereItIsWhileThePreviewGrows() async throws {
        defer { window.close() }
        try await settle()
        let scroll = try #require(views(NSScrollView.self).first { ($0.documentView?.frame.height ?? 0) > $0.frame.height })
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 300))
        scroll.reflectScrolledClipView(scroll.contentView)
        try await settle()
        let height = scroll.frame.height
        let position = try fieldPosition()
        model.setField("appearance/font/size", text: "60")
        try await settle()
        #expect(scroll.frame.height < height - 20)
        #expect(abs(try fieldPosition() - position) < 1)
        model.setField("appearance/font/size", text: "16")
        try await settle()
        #expect(abs(try fieldPosition() - position) < 1)
    }

    @Test func aRefusedSaveShowsTheFieldInAClosedSection() async throws {
        defer { window.close() }
        try await settle()
        let closed = views(NSTextField.self).filter(\.isEditable).count
        model.setField("appearance/shadow_size", text: "abc")
        try await settle()
        let save = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "s", charactersIgnoringModifiers: "s", isARepeat: false, keyCode: 1))
        #expect(window.performKeyEquivalent(with: save))
        try await settle()
        let fields = views(NSTextField.self).filter(\.isEditable)
        #expect(fields.count > closed)
        let field = try #require(fields.first { $0.stringValue == "abc" })
        #expect(field.visibleRect.contains(field.bounds))
        #expect(field.currentEditor() != nil)
    }
}
