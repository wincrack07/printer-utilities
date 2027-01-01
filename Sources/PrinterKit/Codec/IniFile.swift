import Foundation

/// A Windows-style `.ini` file that keeps unknown keys, comments, blank lines
/// and order intact across load → edit → save.
///
/// Lookups of sections and keys are case-insensitive, like
/// `GetPrivateProfileString`. Values are returned trimmed; an optional pair of
/// surrounding double quotes is kept verbatim (call ``unquoted(_:)`` if needed).
/// Keys before the first section belong to the section named `""`.
public struct IniFile: Equatable, Sendable {
    enum Line: Equatable, Sendable {
        /// Comment, blank or unparseable line, preserved byte for byte.
        case raw(String)
        case section(name: String, raw: String)
        case entry(key: String, value: String, raw: String?)
    }

    private(set) var lines: [Line]
    /// Line separator used when saving. Detected on load (CR LF if the file used it).
    public var lineSeparator: String
    /// Whether the original text ended with a line separator.
    public var endsWithNewline: Bool

    /// An empty file using CR LF, like Windows.
    public init() {
        lines = []
        lineSeparator = "\r\n"
        endsWithNewline = true
    }

    /// Parses ini text.
    public init(text: String) {
        let sep = text.contains("\r\n") ? "\r\n" : "\n"
        lineSeparator = sep
        var body = text
        if body.hasPrefix("\u{FEFF}") { body.removeFirst() }
        endsWithNewline = body.hasSuffix("\n") || body.hasSuffix("\r\n") || body.isEmpty
        var parts = body.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n").map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
        if endsWithNewline, parts.last == "" { parts.removeLast() }
        lines = parts.map(IniFile.parseLine)
    }

    /// Parses ini bytes. UTF-8 (with or without BOM) and UTF-16 with BOM are
    /// detected; anything else is decoded with `fallback` (Windows ANSI files).
    public init(data: Data, fallback: PrinterTextEncoding = .windows1252) {
        let text: String
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            text = String(data: data, encoding: .utf16) ?? ""
        } else if let s = String(data: data, encoding: .utf8) {
            text = s
        } else {
            text = fallback.decode(data)
        }
        self.init(text: text)
    }

    /// Loads a file from disk.
    public init(contentsOf url: URL, fallback: PrinterTextEncoding = .windows1252) throws {
        self.init(data: try Data(contentsOf: url), fallback: fallback)
    }

    private static func parseLine(_ line: String) -> Line {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.isEmpty || t.hasPrefix(";") || t.hasPrefix("#") { return .raw(line) }
        if t.hasPrefix("["), let close = t.firstIndex(of: "]") {
            let name = t[t.index(after: t.startIndex)..<close].trimmingCharacters(in: .whitespaces)
            return .section(name: name, raw: line)
        }
        if let eq = line.firstIndex(of: "=") {
            let key = line[..<eq].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty { return .entry(key: key, value: value, raw: line) }
        }
        return .raw(line)
    }

    // MARK: Reading

    /// Section names in file order (without the implicit `""` section).
    public var sections: [String] {
        lines.compactMap { if case .section(let n, _) = $0 { return n } else { return nil } }
    }

    /// Keys of `section` in file order.
    public func keys(in section: String) -> [String] {
        entryIndices(in: section).compactMap {
            if case .entry(let k, _, _) = lines[$0] { return k } else { return nil }
        }
    }

    /// The value of `key` in `section`, or `nil`.
    public func value(_ key: String, in section: String) -> String? {
        guard let i = index(of: key, in: section), case .entry(_, let v, _) = lines[i] else { return nil }
        return v
    }

    /// `subscript["Section", "Key"]` reads and writes values. Assigning `nil` removes the key.
    public subscript(section: String, key: String) -> String? {
        get { value(key, in: section) }
        set {
            if let newValue { setValue(newValue, for: key, in: section) } else { removeValue(key, in: section) }
        }
    }

    /// Integer value, accepting decimal or `0x` hex. `nil` if missing or not a number.
    public func int(_ key: String, in section: String) -> Int? {
        guard let v = value(key, in: section)?.trimmingCharacters(in: .whitespaces) else { return nil }
        if v.lowercased().hasPrefix("0x") { return Int(v.dropFirst(2), radix: 16) }
        return Int(v)
    }

    /// Boolean value: 1/0, true/false, yes/no, on/off.
    public func bool(_ key: String, in section: String) -> Bool? {
        switch value(key, in: section)?.lowercased() {
        case "1", "true", "yes", "on": return true
        case "0", "false", "no", "off": return false
        default: return nil
        }
    }

    /// Removes one pair of surrounding double quotes.
    public static func unquoted(_ value: String) -> String {
        if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
            return String(value.dropFirst().dropLast())
        }
        return value
    }

    // MARK: Writing

    /// Sets a value. An existing key keeps its position (and its original
    /// spacing around `=` is replaced by `key=value`); a new key is appended
    /// at the end of its section, creating the section at the end if needed.
    public mutating func setValue(_ value: String, for key: String, in section: String) {
        if let i = index(of: key, in: section), case .entry(let k, _, _) = lines[i] {
            lines[i] = .entry(key: k, value: value, raw: nil)
            return
        }
        let newLine = Line.entry(key: key, value: value, raw: nil)
        if let range = sectionRange(section) {
            // Insert after the last entry of the section, before trailing blanks/comments.
            var insertAt = range.upperBound
            var j = range.upperBound - 1
            while j >= range.lowerBound {
                if case .raw = lines[j] { j -= 1; continue }
                insertAt = j + 1
                break
            }
            if j < range.lowerBound { insertAt = range.lowerBound }
            lines.insert(newLine, at: insertAt)
        } else {
            if section.isEmpty {
                lines.insert(newLine, at: firstSectionIndex() ?? lines.count)
            } else {
                lines.append(.section(name: section, raw: "[\(section)]"))
                lines.append(newLine)
            }
        }
    }

    /// Sets an integer value.
    public mutating func setInt(_ value: Int, for key: String, in section: String) {
        setValue(String(value), for: key, in: section)
    }

    /// Removes a key. Does nothing if missing.
    public mutating func removeValue(_ key: String, in section: String) {
        if let i = index(of: key, in: section) { lines.remove(at: i) }
    }

    /// Removes a whole section with its keys and comments.
    public mutating func removeSection(_ section: String) {
        guard let r = sectionRange(section) else { return }
        let start = section.isEmpty ? r.lowerBound : r.lowerBound - 1
        lines.removeSubrange(start..<r.upperBound)
    }

    // MARK: Serialising

    /// The file as text. Unchanged lines are reproduced exactly.
    public var text: String {
        let body = lines.map { line -> String in
            switch line {
            case .raw(let s): return s
            case .section(_, let raw): return raw
            case .entry(let k, let v, let raw): return raw ?? "\(k)=\(v)"
            }
        }.joined(separator: lineSeparator)
        return endsWithNewline && !lines.isEmpty ? body + lineSeparator : body
    }

    /// The file encoded for disk (UTF-8 by default; pass a code page for ANSI files).
    public func data(encoding: PrinterTextEncoding = .utf8) throws -> Data {
        try encoding.encode(text, unmappable: .fail)
    }

    /// Writes the file atomically.
    public func write(to url: URL, encoding: PrinterTextEncoding = .utf8) throws {
        try data(encoding: encoding).write(to: url, options: .atomic)
    }

    // MARK: Index helpers

    private func firstSectionIndex() -> Int? {
        lines.firstIndex { if case .section = $0 { return true } else { return false } }
    }

    /// Range of line indices belonging to `section` (after its header).
    private func sectionRange(_ section: String) -> Range<Int>? {
        if section.isEmpty {
            return 0..<(firstSectionIndex() ?? lines.count)
        }
        guard let header = lines.firstIndex(where: {
            if case .section(let n, _) = $0 { return n.caseInsensitiveCompare(section) == .orderedSame }
            return false
        }) else { return nil }
        var end = header + 1
        while end < lines.count {
            if case .section = lines[end] { break }
            end += 1
        }
        return (header + 1)..<end
    }

    private func entryIndices(in section: String) -> [Int] {
        guard let r = sectionRange(section) else { return [] }
        return r.filter { if case .entry = lines[$0] { return true } else { return false } }
    }

    private func index(of key: String, in section: String) -> Int? {
        entryIndices(in: section).first {
            if case .entry(let k, _, _) = lines[$0] { return k.caseInsensitiveCompare(key) == .orderedSame }
            return false
        }
    }
}
