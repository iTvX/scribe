import Foundation
import ScribeConfig
import Testing

@Suite struct DeployMessageTests {
    static let resources = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Resources")
    static let languages = ["en", "zh-Hans", "zh-Hant"]

    static func strings(_ language: String) throws -> [String: String] {
        let file = resources.appending(path: "\(language).lproj/Localizable.strings")
        return try #require(try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: String])
    }

    static func texts(_ message: DeployMessage, in language: String) throws -> (summary: String, detail: String?, notice: String?) {
        let strings = try strings(language)
        // A missing key shows up as itself, as in the app.
        let localized = { (key: String) in strings[key] ?? key }
        return (message.summary(localized), message.detail(localized), message.notice(localized))
    }

    static let everyMessage: [DeployMessage] = [.start, .success, .failure, .syncFailure]
        + DeployMessage.DiskFull.allCases.map(DeployMessage.diskFull)
        + [.ignoredFiles([
            .init(file: BrokenConfigFile(name: "a.custom.yaml", tabLine: 3), isInTrash: false),
            .init(file: BrokenConfigFile(name: "default.yaml"), isInTrash: true),
            .init(file: BrokenConfigFile(name: "b.custom.yaml"), isInTrash: false),
        ])]

    @Test func deployEventsHaveMessages() {
        #expect(DeployMessage(event: "start") == .start)
        #expect(DeployMessage(event: "success") == .success)
        #expect(DeployMessage(event: "failure") == .failure)
        #expect(DeployMessage(event: "something else") == nil)
    }

    @Test func messagesAreDistinct() {
        let keys = Self.everyMessage.map(\.key)
        #expect(Set(keys).count == keys.count)
    }

    @Test(arguments: languages)
    func everyMessageIsTranslated(language: String) throws {
        for message in Self.everyMessage {
            let texts = try Self.texts(message, in: language)
            for text in [texts.summary, texts.detail, texts.notice].compactMap({ $0 }) {
                #expect(!text.isEmpty)
                #expect(!text.contains("_") && !text.contains("%"), "\(text)")
            }
        }
    }

    @Test func translationsTakeTheSameArguments() throws {
        let english = try Self.strings("en")
        for language in Self.languages.dropFirst() {
            let other = try Self.strings(language)
            for (key, text) in english {
                #expect(other[key].map(Self.arguments) == Self.arguments(text), "\(language): \(key)")
            }
        }
    }

    private static func arguments(_ text: String) -> Int {
        text.matches(of: /%(\d\$)?@/).count
    }

    @Test func brokenFilesAreNamed() throws {
        let one = DeployMessage.ignoredFiles([.init(file: BrokenConfigFile(name: "default.custom.yaml"), isInTrash: false)])
        #expect(try Self.texts(one, in: "zh-Hans").detail == "default.custom.yaml 有语法错误，整个文件没有生效。")
        #expect(try Self.texts(one, in: "zh-Hans").notice == "default.custom.yaml 有语法错误，整个文件没有生效。")
        let several = DeployMessage.ignoredFiles([
            .init(file: BrokenConfigFile(name: "default.yaml"), isInTrash: true),
            .init(file: BrokenConfigFile(name: "default.custom.yaml", tabLine: 3), isInTrash: false),
        ])
        #expect(try Self.texts(several, in: "zh-Hans").detail == """
            default.yaml、default.custom.yaml 有语法错误，整个文件没有生效。\
            default.custom.yaml 第 3 行用了 Tab 缩进。default.yaml 已移到 trash 文件夹。
            """)
        #expect(try Self.texts(several, in: "en").detail == """
            Nothing in default.yaml, default.custom.yaml took effect, because of a syntax error. \
            Line 3 of default.custom.yaml is indented with a tab. default.yaml is now in the trash folder.
            """)
    }

    /// The line near the caret has no room for more; the notification has.
    @Test func theLineNearTheCaretNamesTwoFiles() throws {
        func message(_ names: String...) -> DeployMessage {
            .ignoredFiles(names.map { .init(file: BrokenConfigFile(name: "\($0).custom.yaml"), isInTrash: false) })
        }
        #expect(try Self.texts(message("default", "scribe"), in: "zh-Hans").notice
            == "default.custom.yaml、scribe.custom.yaml 有语法错误，整个文件没有生效。")
        let five = message("default", "squirrel", "scribe", "luna_pinyin", "stroke")
        #expect(try Self.texts(five, in: "zh-Hans").notice == "default.custom.yaml、squirrel.custom.yaml 等 5 个文件有语法错误，都没有生效。")
        #expect(try Self.texts(five, in: "zh-Hant").notice == "default.custom.yaml、squirrel.custom.yaml 等 5 個檔案有語法錯誤，都沒有生效。")
        #expect(try Self.texts(five, in: "en").notice
            == "Nothing in 5 files (default.custom.yaml, squirrel.custom.yaml, …) took effect, because of a syntax error.")
        for language in Self.languages {
            #expect(try #require(Self.texts(five, in: language).detail).contains("stroke.custom.yaml"))
        }
    }

    @Test func aFullDiskSaysWhatIsSafeAndWhatToDo() throws {
        for kind in DeployMessage.DiskFull.allCases {
            let texts = try Self.texts(.diskFull(kind), in: "zh-Hans")
            #expect(texts.summary.hasPrefix("磁盘空间不足"))
            #expect(texts.notice == texts.summary)
            #expect(try #require(texts.detail).contains("学到的词都还在"))
        }
        #expect(try #require(Self.texts(.diskFull(.deploy), in: "zh-Hans").detail).contains("200"))
    }
}
