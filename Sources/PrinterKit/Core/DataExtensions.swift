import Foundation

extension Data {
    /// Creates `Data` from a list of byte values.
    public init(bytes: UInt8...) {
        self.init(bytes)
    }

    /// The bytes in `range` (zero-based offsets from `startIndex`), or `nil`
    /// when the range is out of bounds. Safe on slices.
    public func bytes(at range: Range<Int>) -> Data? {
        guard range.lowerBound >= 0, range.upperBound <= count else { return nil }
        let s = startIndex + range.lowerBound
        return Data(self[s..<(s + range.count)])
    }

    /// The byte at zero-based `offset`, or `nil` when out of bounds.
    public func byte(at offset: Int) -> UInt8? {
        guard offset >= 0, offset < count else { return nil }
        return self[startIndex + offset]
    }

    /// Unsigned big-endian 16-bit value at `offset`, or `nil` when out of bounds.
    public func uint16BE(at offset: Int) -> UInt16? {
        guard let b = bytes(at: offset..<(offset + 2)) else { return nil }
        return UInt16(b[b.startIndex]) << 8 | UInt16(b[b.startIndex + 1])
    }

    /// Unsigned little-endian 16-bit value at `offset`, or `nil` when out of bounds.
    public func uint16LE(at offset: Int) -> UInt16? {
        guard let b = bytes(at: offset..<(offset + 2)) else { return nil }
        return UInt16(b[b.startIndex]) | UInt16(b[b.startIndex + 1]) << 8
    }

    /// Unsigned big-endian 32-bit value at `offset`, or `nil` when out of bounds.
    public func uint32BE(at offset: Int) -> UInt32? {
        guard let b = bytes(at: offset..<(offset + 4)) else { return nil }
        return b.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
    }

    /// Unsigned little-endian 32-bit value at `offset`, or `nil` when out of bounds.
    public func uint32LE(at offset: Int) -> UInt32? {
        guard let b = bytes(at: offset..<(offset + 4)) else { return nil }
        return b.reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
    }

    /// True when `pattern` occurs anywhere in the data.
    public func contains(_ pattern: Data) -> Bool {
        guard !pattern.isEmpty else { return true }
        return range(of: pattern) != nil
    }

    /// Appends `value` as two little-endian bytes.
    public mutating func appendUInt16LE(_ value: Int) {
        append(UInt8(truncatingIfNeeded: value))
        append(UInt8(truncatingIfNeeded: value >> 8))
    }

    /// Appends `value` as four little-endian bytes.
    public mutating func appendUInt32LE(_ value: UInt32) {
        for shift in stride(from: 0, to: 32, by: 8) {
            append(UInt8(truncatingIfNeeded: value >> UInt32(shift)))
        }
    }

    /// Returns `self` truncated or right-padded with `pad` to exactly `length` bytes.
    public func fixedLength(_ length: Int, pad: UInt8 = 0) -> Data {
        if count >= length { return Data(prefix(length)) }
        return self + Data(repeating: pad, count: length - count)
    }
}
