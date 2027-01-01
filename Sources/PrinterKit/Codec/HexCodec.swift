import Foundation

/// Parses user-typed hex text and formats bytes as hex.
public enum HexCodec {
    /// How tolerant ``parse(_:mode:)`` is.
    public enum Mode: Sendable {
        /// Tolerant input for hex consoles:
        /// - any whitespace (spaces, tabs, CR, LF) and the separators `,` `;` `-` `:`
        ///   split tokens;
        /// - each token may start with `0x`/`0X` or end with `h`/`H` (`1Bh`);
        /// - a token holds one or more whole bytes (`1B40` → `1B 40`);
        /// - a one-digit token is one byte (`A` → `0A`).
        case lenient
        /// The G80 Utility rule (`StringToByteArray`): only ASCII spaces (0x20)
        /// are removed; the rest must be an even number of hex digits. Tabs,
        /// line breaks, separators, prefixes or odd length are errors.
        case strictG80
    }

    /// Why hex text could not be parsed.
    public enum ParseError: Error, Equatable, Sendable, LocalizedError {
        /// A character that is not a hex digit or an allowed separator,
        /// with its zero-based position in the input (in `Character`s).
        case invalidCharacter(Character, position: Int)
        /// An odd number of hex digits (strict mode, or a lenient token longer than one digit).
        case oddLength(token: String)

        /// Localized English or Spanish message suitable for a dialog.
        public var errorDescription: String? {
            switch self {
            case .invalidCharacter(let c, let p):
                return String(format: PKStrings.text("hex.invalidCharacter", "Invalid hex character “%@” at position %lld."),
                              String(c), Int64(p + 1))
            case .oddLength(let token):
                return String(format: PKStrings.text("hex.oddLength", "Hex value “%@” has an odd number of digits."), token)
            }
        }
    }

    /// Parses hex text into bytes. Empty or separator-only input gives empty `Data`.
    public static func parse(_ text: String, mode: Mode = .lenient) throws -> Data {
        switch mode {
        case .strictG80: return try parseStrict(text)
        case .lenient: return try parseLenient(text)
        }
    }

    private static func parseStrict(_ text: String) throws -> Data {
        var digits: [UInt8] = []
        digits.reserveCapacity(text.utf8.count)
        for (i, ch) in text.enumerated() {
            if ch == " " { continue }
            guard let v = ch.hexDigitValue, ch.isASCII else {
                throw ParseError.invalidCharacter(ch, position: i)
            }
            digits.append(UInt8(v))
        }
        guard digits.count % 2 == 0 else {
            throw ParseError.oddLength(token: text.replacingOccurrences(of: " ", with: ""))
        }
        var out = Data(capacity: digits.count / 2)
        var i = 0
        while i < digits.count {
            out.append(digits[i] << 4 | digits[i + 1])
            i += 2
        }
        return out
    }

    private static let separators: Set<Character> = [",", ";", "-", ":"]

    private static func parseLenient(_ text: String) throws -> Data {
        var out = Data()
        var token = ""
        var tokenStart = 0

        func flush() throws {
            guard !token.isEmpty else { return }
            var t = Substring(token)
            var offset = tokenStart
            if t.count > 2, t.hasPrefix("0x") || t.hasPrefix("0X") {
                t = t.dropFirst(2)
                offset += 2
            } else if t.count > 1, t.hasSuffix("h") || t.hasSuffix("H") {
                t = t.dropLast()
            }
            var digits: [UInt8] = []
            for (j, ch) in t.enumerated() {
                guard ch.isASCII, let v = ch.hexDigitValue else {
                    throw ParseError.invalidCharacter(ch, position: offset + j)
                }
                digits.append(UInt8(v))
            }
            if digits.count == 1 {
                out.append(digits[0])
            } else {
                guard digits.count % 2 == 0 else { throw ParseError.oddLength(token: token) }
                var k = 0
                while k < digits.count {
                    out.append(digits[k] << 4 | digits[k + 1])
                    k += 2
                }
            }
            token = ""
        }

        for (i, ch) in text.enumerated() {
            if ch.isWhitespace || separators.contains(ch) {
                try flush()
            } else {
                if token.isEmpty { tokenStart = i }
                token.append(ch)
            }
        }
        try flush()
        return out
    }

    /// Formats bytes as hex.
    /// - Parameters:
    ///   - separator: placed between bytes (`" "` by default, `""` for the
    ///     G80 contiguous form).
    ///   - uppercase: `1B` vs `1b`.
    ///   - bytesPerLine: insert a line break after this many bytes (nil: one line).
    public static func format(_ data: Data, separator: String = " ", uppercase: Bool = true,
                              bytesPerLine: Int? = nil) -> String {
        let digits: [Character] = uppercase ? Array("0123456789ABCDEF") : Array("0123456789abcdef")
        var s = ""
        s.reserveCapacity(data.count * (2 + separator.count))
        for (i, b) in data.enumerated() {
            if i > 0 {
                if let n = bytesPerLine, n > 0, i % n == 0 {
                    s.append("\n")
                } else {
                    s.append(separator)
                }
            }
            s.append(digits[Int(b >> 4)])
            s.append(digits[Int(b & 0x0F)])
        }
        return s
    }

    /// A classic hex dump: offset, hex bytes and printable ASCII, 16 bytes per line.
    public static func dump(_ data: Data, bytesPerLine: Int = 16) -> String {
        guard bytesPerLine > 0 else { return "" }
        var lines: [String] = []
        var offset = 0
        let bytes = [UInt8](data)
        while offset < bytes.count {
            let row = bytes[offset..<min(offset + bytesPerLine, bytes.count)]
            let hex = HexCodec.format(Data(row)).padding(toLength: bytesPerLine * 3 - 1, withPad: " ", startingAt: 0)
            let ascii = String(row.map { (0x20...0x7E).contains($0) ? Character(UnicodeScalar($0)) : "." })
            lines.append(String(format: "%08X  ", offset) + hex + "  " + ascii)
            offset += bytesPerLine
        }
        return lines.joined(separator: "\n")
    }
}

extension Data {
    /// Parses hex text (see ``HexCodec/parse(_:mode:)``). Returns `nil` on error.
    public init?(hex: String, mode: HexCodec.Mode = .lenient) {
        guard let d = try? HexCodec.parse(hex, mode: mode) else { return nil }
        self = d
    }

    /// Uppercase hex with single spaces: `1B 40`.
    public var hexString: String { HexCodec.format(self) }
}
