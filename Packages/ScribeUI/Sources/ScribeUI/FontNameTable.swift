import CoreText
import Foundation

/// The names a font has in its own file, in every language it has them in.
public struct FontNameTable: Sendable {
    public struct Record: Equatable, Sendable {
        /// 0 is Unicode, 1 Macintosh and 3 Windows.
        public var platform: Int
        /// As the platform numbers them.
        public var language: Int
        /// 1 is the family, which may be one weight of what 16 names; 2 and 17
        /// the style in it; 4 and 18 the full name; 6 the PostScript name.
        public var kind: Int
        public var name: String
    }

    public private(set) var records: [Record] = []

    public init(_ font: CTFont) {
        guard let table = CTFontCopyTable(font, CTFontTableTag(kCTFontTableName), []) as Data? else { return }
        let bytes = [UInt8](table)
        func number(_ offset: Int) -> Int {
            offset + 1 < bytes.count ? Int(bytes[offset]) << 8 | Int(bytes[offset + 1]) : 0
        }
        for start in (0..<number(2)).map({ 6 + $0 * 12 }) {
            let (length, offset) = (number(start + 8), number(4) + number(start + 10))
            guard length > 0, offset + length <= bytes.count,
                  let encoding = Self.encoding(platform: number(start), script: number(start + 2)),
                  let name = String(bytes: bytes[offset..<offset + length], encoding: encoding) else { continue }
            records.append(Record(platform: number(start), language: number(start + 4), kind: number(start + 6), name: name))
        }
    }

    private static func encoding(platform: Int, script: Int) -> String.Encoding? {
        guard platform == 1 else { return platform == 0 || platform == 3 ? .utf16BigEndian : nil }
        let encodings: [Int: CFStringEncodings] = [1: .macJapanese, 2: .macChineseTrad, 3: .macKorean, 25: .macChineseSimp]
        if script == 0 { return .macOSRoman }
        return encodings[script].map { String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding($0.rawValue))) }
    }
}
