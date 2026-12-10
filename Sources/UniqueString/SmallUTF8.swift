//===----------------------------------------------------------------------===//
//
// Inline storage for short UTF-8 strings.
//
// This mirrors the small-string form used by the standard library's `String`:
// two machine words hold the code units, and the most significant byte of the
// second word stores a discriminator together with the code unit count.
//
// |0 1 2 3 4 5 6 7 8 9 A B C D E F| ← hexadecimal byte offset
// |          word 0             | word 1 |
// |          code units                 |D| ← encoded layout
//  ↑                                     ↑
//  first (leftmost) code unit            discriminator (isASCII + count)
//
// The discriminator byte is always the last byte in memory, on both
// little- and big-endian targets.
//
//===----------------------------------------------------------------------===//

internal struct _SmallUTF8 {
    internal typealias RawBitPattern = (UInt, UInt)

    internal var _storage: RawBitPattern

    @inline(__always)
    internal init(rawUnchecked bits: RawBitPattern) {
        self._storage = bits
    }

    @inline(__always)
    internal init() {
        self.init(rawUnchecked: (0, _SmallUTF8.discriminator(count: 0, isASCII: true).littleEndian))
    }
}

extension _SmallUTF8 {
    /// Maximum number of UTF-8 code units stored inline.
    @inline(__always)
    internal static var capacity: Int {
        2 * MemoryLayout<UInt>.size - 1
    }

    @inline(__always)
    internal var rawBits: RawBitPattern {
        _storage
    }

    /// The second word with the discriminator byte restored to its
    /// machine-independent (little-endian) position.
    @inline(__always)
    internal var rawDiscriminatedObject: UInt {
        _storage.1.littleEndian
    }

    @inline(__always)
    internal var count: Int {
        Int(truncatingIfNeeded: (rawDiscriminatedObject >> _SmallUTF8.discriminatorShift) & 0x0F)
    }

    @inline(__always)
    internal var isASCII: Bool {
        (rawDiscriminatedObject >> _SmallUTF8.discriminatorShift) & 0x40 != 0
    }

    @inline(__always)
    internal var isEmpty: Bool {
        count == 0
    }

    @inline(__always)
    private static var discriminatorShift: Int {
        8 * (MemoryLayout<UInt>.size - 1)
    }

    /// The `String`-style discriminator: `1110_xxxx` for ASCII strings and
    /// `1010_xxxx` for non-ASCII ones, where `xxxx` is the code unit count.
    @inline(__always)
    internal static func discriminator(count: Int, isASCII: Bool) -> UInt {
        ((isASCII ? 0xE0 : 0xA0) | UInt(truncatingIfNeeded: count)) << discriminatorShift
    }

    @inline(__always)
    internal init(leading: UInt, trailing: UInt, count: Int) {
        assert(count <= _SmallUTF8.capacity)
        let asciiMask = (UInt.max / 255) &* 0x80
        let isASCII = (leading | trailing) & asciiMask == 0
        let discriminator = _SmallUTF8.discriminator(count: count, isASCII: isASCII)
        self.init(rawUnchecked: (leading, trailing | discriminator.littleEndian))
    }

    /// Raw code units with the discriminator byte cleared.
    @inline(__always)
    internal var zeroTerminatedRawCodeUnits: RawBitPattern {
        var result = _storage
        withUnsafeMutableBytes(of: &result) { buffer in
            buffer[2 * MemoryLayout<UInt>.size - 1] = 0
        }
        return result
    }

    @inline(__always)
    internal init?(_ input: UnsafeBufferPointer<UInt8>) {
        guard input.count <= _SmallUTF8.capacity else { return nil }
        var storage: RawBitPattern = (0, 0)
        withUnsafeMutableBytes(of: &storage) { destination in
            guard let source = input.baseAddress, !input.isEmpty else { return }
            destination.copyMemory(
                from: UnsafeRawBufferPointer(start: source, count: input.count))
        }
        self.init(leading: storage.0, trailing: storage.1, count: input.count)
    }

    /// Appends `bytes` if they fit, returning `false` otherwise.
    @inline(__always)
    internal mutating func append(_ bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        let oldCount = count
        guard oldCount + bytes.count <= _SmallUTF8.capacity else { return false }
        guard let source = bytes.baseAddress, !bytes.isEmpty else { return true }
        var raw = zeroTerminatedRawCodeUnits
        withUnsafeMutableBytes(of: &raw) { destination in
            let start = destination.baseAddress!.advanced(by: oldCount)
            UnsafeMutableRawBufferPointer(start: start, count: bytes.count)
                .copyMemory(from: UnsafeRawBufferPointer(start: source, count: bytes.count))
        }
        self = _SmallUTF8(leading: raw.0, trailing: raw.1, count: oldCount + bytes.count)
        return true
    }

    @inline(__always)
    internal subscript(index: Int) -> UInt8 {
        get {
            var copy = self
            return withUnsafeBytes(of: &copy._storage) { $0[index] }
        }
        set {
            withUnsafeMutableBytes(of: &_storage) { $0[index] = newValue }
        }
    }
}

extension _SmallUTF8 {
    @inline(__always)
    internal borrowing func withUTF8<Result, E: Error>(
        _ body: (UnsafeBufferPointer<UInt8>) throws(E) -> Result
    ) throws(E) -> Result {
        let count = self.count
        var raw = zeroTerminatedRawCodeUnits
        return try withUnsafeBytes(of: &raw) { buffer throws(E) in
            let pointer = buffer.baseAddress!.assumingMemoryBound(to: UInt8.self)
            return try body(UnsafeBufferPointer(start: pointer, count: count))
        }
    }
}
