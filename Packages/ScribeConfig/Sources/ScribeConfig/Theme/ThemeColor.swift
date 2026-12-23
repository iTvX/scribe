/// The colour space a colour scheme's values are given in.
public enum ColorSpace: String, CaseIterable, Sendable {
    case sRGB, displayP3

    /// A scheme's `color_space`: only "display_p3" selects Display P3.
    public init(squirrel name: String?) {
        self = name == "display_p3" ? .displayP3 : .sRGB
    }
}

/// An 8-bit RGBA colour from a colour scheme.
public struct RGBAColor: Hashable, Sendable {
    public var red: UInt8
    public var green: UInt8
    public var blue: UInt8
    public var alpha: UInt8
    public var colorSpace: ColorSpace

    public init(red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8 = 255, colorSpace: ColorSpace = .sRGB) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
        self.colorSpace = colorSpace
    }

    /// Squirrel's colour literal: "0xAABBGGRR", or "0xBBGGRR" with an opaque
    /// alpha. The whole string must match, with a lowercase "0x".
    public init?(squirrel value: String, colorSpace: ColorSpace) {
        guard let bytes = Self.hexBytes(value, after: "0x") else { return nil }
        let opaque = bytes.count == 3 ? [255] + bytes : bytes
        self.init(red: opaque[3], green: opaque[2], blue: opaque[1], alpha: opaque[0], colorSpace: colorSpace)
    }

    /// Scribe's colour literal: "#RRGGBB" or "#RRGGBBAA" in either case. The
    /// whole string must match.
    public init?(scribe value: String, colorSpace: ColorSpace) {
        guard let bytes = Self.hexBytes(value, after: "#") else { return nil }
        self.init(red: bytes[0], green: bytes[1], blue: bytes[2], alpha: bytes.count == 4 ? bytes[3] : 255, colorSpace: colorSpace)
    }

    /// The three or four bytes written as hexadecimal digits after `prefix`,
    /// with nothing else in the string. Not a regex, which is compiled again
    /// on every call: every theme's colours are read each time the themes are,
    /// and the settings app does that many times for each change.
    private static func hexBytes(_ value: String, after prefix: String) -> [UInt8]? {
        guard value.utf8.starts(with: prefix.utf8) else { return nil }
        let digits = value.utf8.dropFirst(prefix.utf8.count).compactMap { Character(Unicode.Scalar($0)).hexDigitValue }
        guard digits.count == 6 || digits.count == 8, digits.count == value.utf8.count - prefix.utf8.count else { return nil }
        return stride(from: 0, to: digits.count, by: 2).map { UInt8(digits[$0] << 4 | digits[$0 + 1]) }
    }

    public var redComponent: Double { Double(red) / 255 }
    public var greenComponent: Double { Double(green) / 255 }
    public var blueComponent: Double { Double(blue) / 255 }
    public var alphaComponent: Double { Double(alpha) / 255 }

    /// "#RRGGBBAA", for snapshots and the settings UI.
    public var hex: String {
        "#" + Self.hexDigits([red, green, blue, alpha])
    }

    /// Squirrel's "0xAABBGGRR".
    public var squirrelLiteral: String {
        "0x" + Self.hexDigits([alpha, blue, green, red])
    }

    /// Scribe's "#RRGGBB", or "#RRGGBBAA" when the colour is not opaque.
    public var scribeLiteral: String {
        "#" + Self.hexDigits(alpha == 255 ? [red, green, blue] : [red, green, blue, alpha])
    }

    private static func hexDigits(_ bytes: [UInt8]) -> String {
        bytes.map { byte in
            let digits = String(byte, radix: 16, uppercase: true)
            return digits.count == 1 ? "0" + digits : digits
        }.joined()
    }
}

/// The AppKit system colours Squirrel's native palette uses.
public enum SystemColor: String, Sendable {
    case windowBackground, label, secondaryLabel, selectedTextBackground, gray
}

/// A theme colour, resolved to an NSColor by the renderer.
public indirect enum ThemeColor: Equatable, Sendable {
    case rgba(RGBAColor)
    case system(SystemColor)
    /// Squirrel's label colour: (2 × foreground + background) / 3 per component, alpha included, in deviceRGB.
    case blend(foreground: ThemeColor, background: ThemeColor)

    /// The system's label colours are partly transparent.
    var isOpaque: Bool {
        switch self {
        case .rgba(let color): color.alpha == 255
        case .system(let color): color != .label && color != .secondaryLabel
        case .blend(let foreground, let background): foreground.isOpaque && background.isOpaque
        }
    }
}
