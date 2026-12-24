import Foundation
@testable import RimeKit
import Testing

@MainActor @Suite struct ParseCheckTests {
    let engine = LibrimeEngine.shared

    @Test(arguments: [
        "patch:\n  menu/page_size: 8\n    style: 1\n",  // over-indented
        "patch:\n  schema_list:\n    - schema: a\n   - schema: b\n",  // a list item one space short
        "patch:\n\tmenu/page_size: 8\n",
        "a: b: c\n",
        "patch: [1, 2\n",
        "a: @x\n",
    ])
    func syntaxErrorsAreFound(yaml: String) {
        #expect(engine.canParse(yaml: Data(yaml.utf8)) == false)
        #expect(engine.withConfig(.yaml(yaml)) { _ in true } == nil)
    }

    @Test(arguments: [
        "", "\n\n", "# only a comment\n", "\u{FEFF}patch:\n  a: 1\n", "patch:\r\n  a: 1\r\n", "patch:\n",
        "---\npatch: {a: 1, \"b/c\": [x, y]}\n...\n", "%YAML 1.2\n---\na: 1\n", "just a word\n", "- a\n- b\n",
        "a: &x {b: 1}\nc: *x\n", "a: !unset\n", "? a\n: b\n", "a: |\n\ttab in a block\n  b\n".replacingOccurrences(of: "\t", with: "  \t"),
        "a: 1\na: 2\n",
        // A quote left open at the end is one librime closes itself.
        "patch:\n  a: \"open\n",
        "'键': \"值\"\n", "a: 1 # 注释\n",
    ])
    func unusualYAMLIsFine(yaml: String) {
        #expect(engine.canParse(yaml: Data(yaml.utf8)) == true)
    }

    /// librime reads the bytes of a file, whatever the encoding.
    @Test func otherEncodings() {
        #expect(engine.canParse(yaml: Data([0x23, 0xB2, 0xE2, 0x0A]) + Data("a: 1\n".utf8)) == true)
        // UTF-16 does not fit in a C string: say nothing rather than guess.
        #expect(engine.canParse(yaml: "a: b: c\n".data(using: .utf16)!) == nil)
    }
}
