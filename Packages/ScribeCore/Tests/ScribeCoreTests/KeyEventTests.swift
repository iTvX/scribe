import ScribeCore
import Testing

@Test(arguments: [
    ("a", KeyEvent(0x61)),
    ("A", KeyEvent(0x41)),
    ("1", KeyEvent(0x31)),
    ("space", KeyEvent(Keysym.space)),
    ("Return", KeyEvent(Keysym.return)),
    ("Page_Down", KeyEvent(Keysym.pageDown)),
    ("numbersign", KeyEvent(0x23)),
    ("Shift+Return", KeyEvent(Keysym.return, modifiers: .shift)),
    ("Control+Shift+a", KeyEvent(0x61, modifiers: [.control, .shift])),
    ("Release+Shift_L", KeyEvent(Keysym.shiftL, modifiers: .release)),
    ("F12", KeyEvent(Keysym.function(12))),
    ("KP_5", KeyEvent(Keysym.keypad(5))),
    ("Shift++", KeyEvent(0x2b, modifiers: .shift)),
])
func parsesKeyNames(name: String, key: KeyEvent) {
    #expect(KeyEvent(name: name) == key)
}

@Test(arguments: ["", "Hyper+a", "nosuchkey", "ab", "Shift+"])
func rejectsUnknownNames(name: String) {
    #expect(KeyEvent(name: name) == nil)
}

@Test(arguments: ["a", "space", "Return", "Control+Shift+a", "Release+Shift_L", "Page_Up"])
func descriptionRoundTrips(name: String) throws {
    let key = try #require(KeyEvent(name: name))
    #expect(key.description == name)
    #expect(KeyEvent(name: key.description) == key)
}

@Test func nonLatinCharactersUseUnicodeKeysyms() {
    #expect(Keysym.character("é") == 0xe9)
    #expect(Keysym.character("中") == 0x0100_4e2d)
}

/// librime reads a bare character only when it is the whole key, so a
/// shortcut written to default.yaml needs X11 names: "Control+grave".
@Test(arguments: [
    (KeyEvent(0x60, modifiers: .control), "Control+grave"),
    (KeyEvent(0x2c, modifiers: .control), "Control+comma"),
    (KeyEvent(0x2b, modifiers: [.control, .shift]), "Control+Shift+plus"),
    (KeyEvent(0x61, modifiers: .control), "Control+a"),
    (KeyEvent(0x5a, modifiers: .shift), "Shift+Z"),
    (KeyEvent(0x37, modifiers: .alt), "Alt+7"),
    (KeyEvent(Keysym.space, modifiers: .control), "Control+space"),
    (KeyEvent(Keysym.function(4)), "F4"),
    (KeyEvent(Keysym.function(13)), "F13"),
    (KeyEvent(Keysym.function(35)), "F35"),
    (KeyEvent(Keysym.keypad(1), modifiers: .control), "Control+KP_1"),
])
func namesKeysForTheConfiguration(key: KeyEvent, name: String) {
    #expect(key.configName == name)
    #expect(KeyEvent(name: name) == key)
}

@Test func everyPrintableASCIIKeyHasAConfigurationName() throws {
    for code in Int32(0x21)...Int32(0x7e) {
        let name = try #require(Keysym.configName(of: code), "no name for 0x\(String(code, radix: 16))")
        #expect(name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) })
        #expect(KeyEvent(name: "Control+\(name)") == KeyEvent(code, modifiers: .control))
    }
}

@Test func keysTheConfigurationCannotNameAreRefused() {
    #expect(Keysym.configName(of: Keysym.character("é")) == nil)
    #expect(Keysym.configName(of: Keysym.character("中")) == nil)
    #expect(KeyEvent(Keysym.character("§"), modifiers: .control).configName == nil)
}
