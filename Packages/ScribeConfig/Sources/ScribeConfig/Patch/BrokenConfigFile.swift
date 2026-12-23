import Foundation
import RimeKit

/// A config file in the user directory that librime cannot parse. librime
/// logs it, leaves the whole file out and still calls the deploy a success.
public struct BrokenConfigFile: Equatable, Sendable {
    public var name: String
    /// The line with the mistake, from 1, where it is certain: a tab in the
    /// indentation, where librime stops too. librime's API gives no line.
    public var tabLine: Int?

    public init(name: String, tabLine: Int? = nil) {
        self.name = name
        self.tabLine = tabLine
    }

    /// Nil unless librime reads `name` in `directory` and cannot parse it. A
    /// missing file, a link to nothing, a folder, or a file nobody may read
    /// is something else, and so is one that cannot be checked.
    @MainActor
    public init?(named name: String, in directory: URL, engine: LibrimeEngine = .shared) {
        let path = directory.appending(path: name).resolvingSymlinksInPath().path(percentEncoded: false)
        let type = (try? FileManager.default.attributesOfItem(atPath: path))?[.type] as? FileAttributeType
        guard type == .typeRegular, let data = FileManager.default.contents(atPath: path) else { return nil }
        self.init(name: name, data: data, engine: engine)
    }

    /// Nil unless librime cannot parse `data`.
    @MainActor
    init?(name: String, data: Data, engine: LibrimeEngine) {
        guard engine.canParse(yaml: data) == false else { return nil }
        self.init(name: name, tabLine: Self.tabLine(in: data, engine: engine))
    }

    /// The first line indented with a tab, if the text parses up to it and
    /// no longer with it.
    @MainActor
    private static func tabLine(in data: Data, engine: LibrimeEngine) -> Int? {
        guard let text = CustomPatchWriter.utf8Text(data) else { return nil }
        do {
            _ = try PatchDocument(parsing: text)
            return nil
        } catch {
            guard case .unsupportedLayout(let line, .tabIndentation) = error else { return nil }
            let lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
            guard line <= lines.count,
                  engine.canParse(yaml: Data(lines[..<(line - 1)].joined(separator: [UInt8(ascii: "\n")]))) == true,
                  engine.canParse(yaml: Data(lines[..<line].joined(separator: [UInt8(ascii: "\n")]))) == false
            else { return nil }
            return line
        }
    }
}
