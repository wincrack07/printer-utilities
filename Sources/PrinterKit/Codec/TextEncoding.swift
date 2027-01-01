import Foundation

/// How line breaks are rewritten before encoding.
public enum LineEnding: String, Sendable, Codable, CaseIterable {
    /// Keep the text as is.
    case unchanged
    /// Every CR LF, CR or LF becomes LF (0A).
    case lf
    /// Every CR LF, CR or LF becomes CR LF (0D 0A), like a Windows text box.
    case crlf
    /// Every CR LF, CR or LF becomes CR (0D).
    case cr

    /// Applies the normalisation to `text`.
    public func apply(to text: String) -> String {
        guard self != .unchanged else { return text }
        // Swift treats "\r\n" as one Character; normalise at the scalar level.
        var out = String.UnicodeScalarView()
        let scalars = Array(text.unicodeScalars)
        let eol: [Unicode.Scalar] = {
            switch self {
            case .lf: return ["\n"]
            case .crlf: return ["\r", "\n"]
            case .cr: return ["\r"]
            case .unchanged: return []
            }
        }()
        var i = 0
        while i < scalars.count {
            let s = scalars[i]
            if s == "\r" {
                out.append(contentsOf: eol)
                if i + 1 < scalars.count, scalars[i + 1] == "\n" { i += 1 }
            } else if s == "\n" {
                out.append(contentsOf: eol)
            } else {
                out.append(s)
            }
            i += 1
        }
        return String(out)
    }
}

/// What to do with characters the target encoding cannot represent.
public enum UnmappablePolicy: Sendable, Hashable {
    /// Throw ``TextEncodingError/unmappable(_:position:)``.
    case fail
    /// Write this byte instead (usually `?`, 0x3F).
    case replace(UInt8)
    /// Drop the character.
    case skip

    /// Replace with `?`.
    public static let question = UnmappablePolicy.replace(0x3F)
}

/// Text encoding errors.
public enum TextEncodingError: Error, Equatable, Sendable, LocalizedError {
    /// The character at zero-based `position` (in `Character`s) has no
    /// representation in the target code page.
    case unmappable(Character, position: Int)
    /// macOS has no converter for this Windows code page.
    case unsupportedCodePage(Int)

    /// Localized English or Spanish message suitable for a dialog.
    public var errorDescription: String? {
        switch self {
        case .unmappable(let c, let p):
            return String(format: PKStrings.text("text.unmappable", "“%@” (position %lld) cannot be printed in this code page."),
                          String(c), Int64(p + 1))
        case .unsupportedCodePage(let cp):
            return String(format: PKStrings.text("text.unsupported", "Code page %lld is not available."), Int64(cp))
        }
    }
}

/// A printer text encoding identified by its Windows code page number.
///
/// Conversion uses CoreFoundation (`CFStringConvertWindowsCodepageToEncoding`).
/// Code page 858 (850 with € at D5) and 20936 (GB2312) are mapped by hand
/// because CoreFoundation has no Windows mapping for them.
public struct PrinterTextEncoding: Hashable, Sendable, Identifiable, CustomStringConvertible {
    /// Windows code page number (437, 936, 54936, …). 65001 is UTF-8.
    public let codePage: Int
    /// English name, e.g. "Western (DOS Latin 1)".
    public let name: String
    let cfEncoding: UInt32
    let euroAtD5: Bool

    /// The numeric Windows code page.
    public var id: Int { codePage }
    /// Code page number and converter name.
    public var description: String { "\(codePage) \(name)" }

    /// The encoding for a Windows code page, or `nil` if macOS cannot convert it.
    public static func windowsCodePage(_ codePage: Int) -> PrinterTextEncoding? {
        switch codePage {
        case 858:
            return PrinterTextEncoding(codePage: 858, name: "Western (DOS Latin 1 + Euro)",
                                       cfEncoding: CFStringConvertWindowsCodepageToEncoding(850), euroAtD5: true)
        case 20936:
            return make(codePage: 20936, cf: CFStringEncoding(CFStringEncodings.EUC_CN.rawValue), name: "Simplified Chinese (GB2312)")
        case 65001:
            return PrinterTextEncoding(codePage: 65001, name: "Unicode (UTF-8)",
                                       cfEncoding: CFStringBuiltInEncodings.UTF8.rawValue, euroAtD5: false)
        // CoreFoundation maps these to the BOM-writing UTF-16/UTF-32 encodings, which would put
        // FF FE in front of every write. Windows' 1200 and 65005 are little-endian without a BOM.
        case 1200:
            return make(codePage: 1200, cf: CFStringBuiltInEncodings.UTF16LE.rawValue, name: "Unicode (UTF-16LE)")
        case 65005:
            return make(codePage: 65005, cf: CFStringBuiltInEncodings.UTF32LE.rawValue, name: "Unicode (UTF-32LE)")
        default:
            guard codePage > 0, codePage <= Int(UInt32.max) else { return nil }
            let cf = CFStringConvertWindowsCodepageToEncoding(UInt32(codePage))
            return make(codePage: codePage, cf: cf, name: nil)
        }
    }

    private static func make(codePage: Int, cf: CFStringEncoding, name: String?) -> PrinterTextEncoding? {
        guard cf != kCFStringEncodingInvalidId, CFStringIsEncodingAvailable(cf) else { return nil }
        let n = name ?? (CFStringGetNameOfEncoding(cf) as String?) ?? "CP\(codePage)"
        return PrinterTextEncoding(codePage: codePage, name: n, cfEncoding: cf, euroAtD5: false)
    }

    /// Code pages commonly used by ESC/POS printers, in menu order. Only the
    /// ones macOS can convert are included.
    public static let common: [PrinterTextEncoding] = [
        437, 850, 852, 858, 860, 863, 865, 866, 737, 775, 855, 857, 862, 864, 869,
        1250, 1251, 1252, 1253, 1254, 1255, 1256, 1257, 1258, 874,
        932, 936, 54936, 20936, 949, 950, 51949, 28591, 28592, 28605, 65001,
    ].compactMap(windowsCodePage)

    /// Original IBM PC character set.
    public static let cp437 = windowsCodePage(437)!
    /// DOS Western Europe.
    public static let cp850 = windowsCodePage(850)!
    /// DOS Western Europe with the euro sign.
    public static let cp858 = windowsCodePage(858)!
    /// Western Windows ANSI.
    public static let windows1252 = windowsCodePage(1252)!
    /// Shift-JIS as Windows uses it (CP932).
    public static let shiftJIS = windowsCodePage(932)!
    /// GBK (CP936).
    public static let gbk = windowsCodePage(936)!
    /// GB18030 (CP54936).
    public static let gb18030 = windowsCodePage(54936)!
    /// GB2312 / EUC-CN (CP20936).
    public static let gb2312 = windowsCodePage(20936)!
    /// Big5 as Windows uses it (CP950).
    public static let big5 = windowsCodePage(950)!
    /// Korean Unified Hangul Code (CP949, a superset of EUC-KR).
    public static let korean = windowsCodePage(949)!
    /// EUC-KR (CP51949).
    public static let eucKR = windowsCodePage(51949)!
    /// Unicode UTF-8 without a byte-order mark.
    public static let utf8 = windowsCodePage(65001)!

    /// The Windows "ANSI" code page a Windows machine with this locale would
    /// use (`Encoding.Default`). Useful to reproduce vendor tools that encode
    /// with the system code page.
    public static func windowsANSI(for locale: Locale = .current) -> PrinterTextEncoding {
        let lang = locale.language.languageCode?.identifier ?? "en"
        let script = locale.language.script?.identifier
        let region = locale.region?.identifier
        let cp: Int
        switch lang {
        case "zh":
            cp = (script == "Hant" || region == "TW" || region == "HK" || region == "MO") ? 950 : 936
        case "ja": cp = 932
        case "ko": cp = 949
        case "th": cp = 874
        case "vi": cp = 1258
        case "ru", "uk", "be", "bg", "sr", "mk", "kk": cp = 1251
        case "pl", "cs", "sk", "hu", "ro", "hr", "sl", "bs", "sq": cp = 1250
        case "el": cp = 1253
        case "tr", "az": cp = 1254
        case "he": cp = 1255
        case "ar", "fa", "ur": cp = 1256
        case "lt", "lv", "et": cp = 1257
        default: cp = 1252
        }
        return windowsCodePage(cp) ?? .windows1252
    }

    // MARK: Encoding

    /// Encodes `text` for the printer.
    /// - Parameters:
    ///   - lineEnding: line break normalisation applied first.
    ///   - unmappable: what to do with characters this code page lacks.
    public func encode(_ text: String, lineEnding: LineEnding = .unchanged,
                       unmappable: UnmappablePolicy = .question) throws -> Data {
        let normalized = lineEnding.apply(to: text)
        if !euroAtD5, let whole = Self.convert(normalized, cfEncoding) {
            return whole
        }
        var out = Data()
        for (i, ch) in normalized.enumerated() {
            if let bytes = encodeCharacter(ch) {
                out.append(bytes)
                continue
            }
            switch unmappable {
            case .fail: throw TextEncodingError.unmappable(ch, position: i)
            case .replace(let b): out.append(b)
            case .skip: break
            }
        }
        return out
    }

    /// Encodes and then truncates or zero-pads to exactly `length` bytes,
    /// as fixed-size device fields (serial numbers, Wi-Fi names) require.
    /// Truncation is byte-wise and may cut a multi-byte character.
    public func encode(_ text: String, fixedLength length: Int, pad: UInt8 = 0,
                       unmappable: UnmappablePolicy = .question) throws -> Data {
        try encode(text, unmappable: unmappable).fixedLength(length, pad: pad)
    }

    /// True when every character of `text` exists in this code page.
    public func canEncode(_ text: String) -> Bool {
        (try? encode(text, unmappable: .fail)) != nil
    }

    private func encodeCharacter(_ ch: Character) -> Data? {
        if euroAtD5 {
            if ch == "€" { return Data([0xD5]) }
            if ch == "\u{0131}" { return nil } // ı lives at D5 in CP850 only
        }
        return Self.convert(String(ch), cfEncoding)
    }

    private static func convert(_ s: String, _ enc: CFStringEncoding) -> Data? {
        if s.isEmpty { return Data() }
        if enc == CFStringBuiltInEncodings.UTF8.rawValue { return Data(s.utf8) }
        guard let d = CFStringCreateExternalRepresentation(nil, s as CFString, enc, 0) else { return nil }
        return d as Data
    }

    // MARK: Decoding

    /// Decodes printer bytes to text. Undecodable bytes become U+FFFD.
    public func decode(_ data: Data) -> String {
        if data.isEmpty { return "" }
        if cfEncoding == CFStringBuiltInEncodings.UTF8.rawValue {
            return String(decoding: data, as: UTF8.self)
        }
        if euroAtD5 {
            var result = ""
            var run = Data()
            func flushRun() {
                if !run.isEmpty { result += Self.decodeRun(run, cfEncoding); run.removeAll() }
            }
            for b in data {
                if b == 0xD5 { flushRun(); result += "€" } else { run.append(b) }
            }
            flushRun()
            return result
        }
        return Self.decodeRun(data, cfEncoding)
    }

    private static func decodeRun(_ data: Data, _ enc: CFStringEncoding) -> String {
        if let s = CFStringCreateFromExternalRepresentation(nil, data as CFData, enc) {
            return s as String
        }
        // Decode byte by byte for single-byte sets, keep going past bad bytes.
        var out = ""
        for b in data {
            if let s = CFStringCreateFromExternalRepresentation(nil, Data([b]) as CFData, enc) {
                out += s as String
            } else {
                out += "\u{FFFD}"
            }
        }
        return out
    }
}

/// Short name for the printer's Windows code-page converter.
public typealias TextEncoding = PrinterTextEncoding
