import Foundation
import PrinterKit

/// Hex text handling of the main edit box (§2.4).
public enum POSHex {
    /// Parse hex text with the original's pair scan (@41d690). Separators are space, CR, LF and,
    /// unlike the original, tab. From each non-separator character, two characters form a byte;
    /// a character followed by a separator or the end is a byte on its own, so `123` is `12 03`
    /// and `1B40` is `1B 40`. Any other character throws ``POSError/invalidHex``.
    public static func parse(_ text: String) throws -> Data {
        let chars = Array(text.unicodeScalars)
        func separator(_ c: Unicode.Scalar) -> Bool { c == " " || c == "\t" || c == "\r" || c == "\n" }
        func nibble(_ c: Unicode.Scalar) throws -> UInt8 {
            guard c.isASCII, let v = Character(c).hexDigitValue else { throw POSError.invalidHex }
            return UInt8(v)
        }
        var out = Data()
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if separator(c) {
                i += 1
                continue
            }
            if i + 1 == chars.count || separator(chars[i + 1]) {
                out.append(try nibble(c))
            } else {
                out.append(try nibble(c) << 4 | nibble(chars[i + 1]))
            }
            i += 2
        }
        return out
    }

    /// The HEX view of bytes: ` %02X` per byte and a line break after every `0A`.
    public static func format(_ data: Data) -> String {
        var out = ""
        for byte in data {
            out += String(format: " %02X", byte)
            if byte == 0x0A { out += "\n" }
        }
        return out
    }
}

/// One of the three content tabs of the main window.
public struct ContentBuffer: Equatable, Sendable, Codable {
    /// Edit box text (plain text or hex, depending on ``hexMode``).
    public var text: String
    /// HEX checkbox state of this tab.
    public var hexMode: Bool

    /// A tab with text in plain mode.
    public init(text: String = "", hexMode: Bool = false) {
        self.text = text
        self.hexMode = hexMode
    }

    /// The bytes this tab represents: hex parsed, or text in the InputBox code page with CR LF line ends.
    public func payload(encoding: PrinterTextEncoding) throws -> Data {
        guard !text.isEmpty else { throw POSError.emptyInput }
        let data = hexMode ? try POSHex.parse(text) : try encoding.encode(text, lineEnding: .crlf, unmappable: .question)
        guard !data.isEmpty else { throw POSError.emptyInput }
        return data
    }

    /// Toggle HEX (`ctl 1024`): converts the text to the hex view or back.
    public func toggledHex(encoding: PrinterTextEncoding) throws -> ContentBuffer {
        if hexMode {
            let bytes = try POSHex.parse(text)
            let decoded = encoding.decode(bytes).replacingOccurrences(of: "\r\n", with: "\n")
            return ContentBuffer(text: decoded, hexMode: false)
        }
        let bytes = try encoding.encode(text, lineEnding: .crlf, unmappable: .question)
        return ContentBuffer(text: POSHex.format(bytes), hexMode: true)
    }
}

/// Builds the writes of the main Print button (`ctl 1031`).
public enum PrintJobBuilder {
    /// Timestamp format of the main window clock: `%Y-%m-%d %H:%M:%S`.
    public static func clockText(_ date: Date, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.string(from: date)
    }

    /// Allowed repeat count (the Rep spin).
    public static let copiesRange = 1...9999

    /// Writes for `copies` copies. Per copy: optional `No.%d\r\n`, the payload, and an optional
    /// `\r\n<timestamp>\r\n` encoded in the InputBox code page (the original appended UTF-16).
    public static func job(payload: Data, copies: Int, numbered: Bool, timestamp: String?,
                           encoding: PrinterTextEncoding) throws -> [Data] {
        guard !payload.isEmpty else { throw POSError.emptyInput }
        try POSCommand.check("Rep", copies, copiesRange)
        var sends: [Data] = []
        for copy in 1...copies {
            if numbered { sends.append(Data("No.\(copy)\r\n".utf8)) }
            sends.append(payload)
            if let timestamp {
                sends.append(try encoding.encode("\r\n\(timestamp)\r\n", unmappable: .question))
            }
        }
        return sends
    }

    /// AutoSend payload: the cut `1D 56 01 0A 0A` when CutPaper is checked, else the tab's bytes.
    public static func autoSendPayload(_ buffer: ContentBuffer, cutPaper: Bool, encoding: PrinterTextEncoding) throws -> Data {
        cutPaper ? POSCommand.autoSendCut : try buffer.payload(encoding: encoding)
    }
}
