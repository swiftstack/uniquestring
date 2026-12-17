//===----------------------------------------------------------------------===//
//
// A UTF-8 string with unique storage.
//
// Strings that fit in `_SmallUTF8.capacity` code units live inline in the
// value itself, using the same representation tricks as the standard
// library's `String`. Longer strings own a `UniqueArray<UInt8>`.
//
// The type is noncopyable: there is exactly one owner of the storage, so no
// reference counting or copy-on-write machinery is involved. Use `clone()`
// when an independent copy is needed.
//
//===----------------------------------------------------------------------===//

/// A UTF-8 string with unique storage.
///
/// `UniqueString` is a noncopyable value type: passing it around moves the
/// storage, and `clone()` makes an explicit deep copy.
///
/// Short strings are stored inline, without any heap allocation. Longer ones
/// are backed by a `UniqueArray<UInt8>`.
///
/// The contents are always well-formed UTF-8. Initializers that take arbitrary
/// bytes repair ill-formed subsequences with U+FFFD, matching
/// `String(decoding:as: UTF8.self)`.
public struct UniqueString: ~Copyable {
    internal enum _Storage: ~Copyable {
        case small(_SmallUTF8)
        case large(UniqueArray<UInt8>)
    }

    internal var _storage: _Storage

    internal init(storage: consuming _Storage) {
        self._storage = storage
    }
}

// MARK: - Creation

extension UniqueString {
    /// Creates an empty string.
    public init() {
        self.init(storage: .small(_SmallUTF8()))
    }

    /// Creates a string from UTF-8 code units, replacing ill-formed
    /// subsequences with U+FFFD.
    ///
    /// This is `String(decoding:as: UTF8.self)` without the encoding
    /// parameter: `UniqueString` only understands UTF-8.
    ///
    /// - Parameter codeUnits: A collection of UTF-8 code units.
    public init<C: Collection>(decoding codeUnits: C) where C.Element == UInt8 {
        var result = UniqueString()
        result.append(decoding: codeUnits)
        self = result
    }

    /// Creates a string from code units that are already well-formed UTF-8.
    ///
    /// No validation is performed: the caller has already checked the bytes
    /// (a document parser validates the whole input once). Use
    /// `init(decoding:)` for arbitrary bytes.
    public init(copying bytes: Span<UInt8>) {
        var result = UniqueString()
        bytes.withUnsafeBufferPointer { buffer in
            result._append(validUTF8: buffer)
        }
        self = result
    }

    /// Creates a string taking ownership of already-valid UTF-8 bytes.
    ///
    /// Short contents are moved into the inline storage and the array is
    /// released; long ones become the string's storage without a copy.
    public init(taking array: consuming UniqueArray<UInt8>) {
        let small = array.span.withUnsafeBufferPointer { _SmallUTF8($0) }
        if let small {
            self.init(storage: .small(small))
        } else {
            self.init(storage: .large(array))
        }
    }

    /// Creates a string from a compile-time literal.
    ///
    /// `UniqueString` cannot conform to `ExpressibleByStringLiteral` because
    /// the literal protocols require `Copyable`; this initializer accepts a
    /// literal explicitly and copies its bytes once.
    public init(_ literal: StaticString) {
        var result = UniqueString()
        literal.withUTF8Buffer { buffer in
            result._append(validUTF8: buffer)
        }
        self = result
    }
}

// MARK: - Inspecting

extension UniqueString {
    /// A Boolean value indicating whether the string contains no code units.
    public var isEmpty: Bool {
        utf8Count == 0
    }

    /// The number of UTF-8 code units in the string.
    public var utf8Count: Int {
        switch _storage {
        case .small(let small):
            return small.count
        case .large(let array):
            return array.count
        }
    }

    /// A Boolean value indicating whether every code unit is ASCII.
    public var isASCII: Bool {
        switch _storage {
        case .small(let small):
            return small.isASCII
        case .large(let array):
            var result = true
            array.span.withUnsafeBufferPointer { buffer in
                result = buffer.allSatisfy { $0 < 0x80 }
            }
            return result
        }
    }

    /// Calls `body` with a contiguous view of the UTF-8 code units.
    ///
    /// The buffer is only valid for the duration of the call. The string is
    /// borrowed, not copied, for the duration of `body`.
    public borrowing func withUTF8<R, E: Error>(
        _ body: (UnsafeBufferPointer<UInt8>) throws(E) -> R
    ) throws(E) -> R {
        switch _storage {
        case .small(let small):
            return try small.withUTF8(body)
        case .large(let array):
            return try array.span.withUnsafeBufferPointer(body)
        }
    }

    /// Calls `body` with a span of the UTF-8 code units.
    ///
    /// The same view as `withUTF8`, typed as `Span`: what a caller that only
    /// indexes or iterates (rather than treating it as a `Collection`) needs.
    /// The span cannot escape the call.
    public borrowing func withUTF8Span<R, E: Error>(
        _ body: (Span<UInt8>) throws(E) -> R
    ) throws(E) -> R {
        try withUTF8 { buffer throws(E) in try body(buffer.span) }
    }
}

// MARK: - Mutating

extension UniqueString {
    /// Ensures that the storage can hold at least `minimumCapacity` code units
    /// without reallocating.
    public mutating func reserveCapacity(_ minimumCapacity: Int) {
        let newStorage: _Storage
        switch consume _storage {
        case .small(let small):
            if minimumCapacity > _SmallUTF8.capacity {
                var array = UniqueArray<UInt8>(minimumCapacity: minimumCapacity)
                small.withUTF8 { array.append(copying: $0) }
                newStorage = .large(array)
            } else {
                newStorage = .small(small)
            }
        case .large(var array):
            array.reserveCapacity(minimumCapacity)
            newStorage = .large(array)
        }
        self = UniqueString(storage: newStorage)
    }

    /// Removes all code units.
    ///
    /// - Parameter keepingCapacity: Pass `true` to keep the existing storage
    ///   capacity. Small strings stay small either way.
    public mutating func removeAll(keepingCapacity: Bool = false) {
        let newStorage: _Storage
        switch consume _storage {
        case .small:
            newStorage = .small(_SmallUTF8())
        case .large(var array):
            if keepingCapacity {
                array.removeAll()
                newStorage = .large(array)
            } else {
                newStorage = .small(_SmallUTF8())
            }
        }
        self = UniqueString(storage: newStorage)
    }

    /// Appends UTF-8 code units, replacing ill-formed subsequences with
    /// U+FFFD.
    public mutating func append<C: Collection>(
        decoding codeUnits: C
    ) where C.Element == UInt8 {
        let handled: Void? = codeUnits.withContiguousStorageIfAvailable { buffer in
            _append(decoding: buffer)
        }
        if handled == nil {
            let copied = Array(codeUnits)
            copied.withUnsafeBufferPointer { buffer in
                _append(decoding: buffer)
            }
        }
    }

    /// Appends another string.
    public mutating func append(_ other: borrowing UniqueString) {
        other.withUTF8 { buffer in
            _append(validUTF8: buffer)
        }
    }

    /// Appends the UTF-8 encoding of a Unicode scalar.
    public mutating func append(_ scalar: Unicode.Scalar) {
        let value = scalar.value
        switch value {
        case 0..<0x80:
            _append(validByte: UInt8(truncatingIfNeeded: value))
        case 0x80..<0x800:
            _append(validByte: UInt8(truncatingIfNeeded: 0xC0 | value >> 6))
            _append(validByte: UInt8(truncatingIfNeeded: 0x80 | value & 0x3F))
        case 0x800..<0x10000:
            _append(validByte: UInt8(truncatingIfNeeded: 0xE0 | value >> 12))
            _append(validByte: UInt8(truncatingIfNeeded: 0x80 | value >> 6 & 0x3F))
            _append(validByte: UInt8(truncatingIfNeeded: 0x80 | value & 0x3F))
        default:
            _append(validByte: UInt8(truncatingIfNeeded: 0xF0 | value >> 18))
            _append(validByte: UInt8(truncatingIfNeeded: 0x80 | value >> 12 & 0x3F))
            _append(validByte: UInt8(truncatingIfNeeded: 0x80 | value >> 6 & 0x3F))
            _append(validByte: UInt8(truncatingIfNeeded: 0x80 | value & 0x3F))
        }
    }
}

// MARK: - Copying

extension UniqueString {
    /// Returns an independent copy of the string.
    public borrowing func clone() -> UniqueString {
        switch _storage {
        case .small(let small):
            return UniqueString(storage: .small(small))
        case .large(let array):
            return UniqueString(storage: .large(array.clone()))
        }
    }

    /// Returns a Boolean value indicating whether both strings contain the
    /// same UTF-8 code units.
    public borrowing func equals(_ other: borrowing UniqueString) -> Bool {
        guard utf8Count == other.utf8Count else { return false }
        return withUTF8 { lhs in
            other.withUTF8 { rhs in
                lhs.elementsEqual(rhs)
            }
        }
    }
}

// MARK: - Conformances

extension UniqueString: Equatable {
    public static func == (
        lhs: borrowing UniqueString,
        rhs: borrowing UniqueString
    ) -> Bool {
        lhs.equals(rhs)
    }

    public static func == (
        lhs: borrowing UniqueString,
        rhs: String
    ) -> Bool {
        lhs.withUTF8 { bytes in
            rhs.utf8.elementsEqual(bytes)
        }
    }

    public static func == (
        lhs: String,
        rhs: borrowing UniqueString
    ) -> Bool {
        rhs.withUTF8 { bytes in
            lhs.utf8.elementsEqual(bytes)
        }
    }

    public static func == (
        lhs: borrowing UniqueString,
        rhs: StaticString
    ) -> Bool {
        rhs.withUTF8Buffer { rhs in
            lhs.withUTF8 { lhs in
                lhs.elementsEqual(rhs)
            }
        }
    }

    public static func == (
        lhs: StaticString,
        rhs: borrowing UniqueString
    ) -> Bool {
        rhs == lhs
    }
}

// The storage is uniquely owned and made of Sendable bits (words and
// `UniqueArray<UInt8>`); the internal `_Storage` enum is not declared
// Sendable, which is what the unchecked covers.
extension UniqueString: @unchecked Sendable {}

extension UniqueString: Hashable {
    public borrowing func hash(into hasher: inout Hasher) {
        withUTF8 { buffer in
            hasher.combine(bytes: UnsafeRawBufferPointer(
                start: buffer.baseAddress, count: buffer.count))
        }
    }
}

// MARK: - Internal storage

extension UniqueString {
    internal var isSmall: Bool {
        switch _storage {
        case .small:
            return true
        case .large:
            return false
        }
    }

    /// Appends code units, validating incrementally and repairing errors.
    internal mutating func _append(decoding input: UnsafeBufferPointer<UInt8>) {
        var remaining = input
        while true {
            switch _validateUTF8(remaining) {
            case .success:
                _append(validUTF8: remaining)
                return
            case .error(let broken):
                _append(validUTF8: UnsafeBufferPointer(
                    rebasing: remaining[..<broken.lowerBound]))
                _appendReplacementCharacter()
                remaining = UnsafeBufferPointer(
                    rebasing: remaining[broken.upperBound...])
            }
        }
    }

    /// Appends code units that are already known to be well-formed UTF-8.
    internal mutating func _append(validUTF8 bytes: UnsafeBufferPointer<UInt8>) {
        guard !bytes.isEmpty else { return }
        let newStorage: _Storage
        switch consume _storage {
        case .small(var small):
            if small.append(bytes) {
                newStorage = .small(small)
            } else {
                var array = UniqueArray<UInt8>(minimumCapacity: small.count + bytes.count)
                small.withUTF8 { array.append(copying: $0) }
                array.append(copying: bytes)
                newStorage = .large(array)
            }
        case .large(var array):
            array.append(copying: bytes)
            newStorage = .large(array)
        }
        self = UniqueString(storage: newStorage)
    }

    /// Appends one byte of a well-formed UTF-8 scalar.
    internal mutating func _append(validByte byte: UInt8) {
        withUnsafePointer(to: byte) { pointer in
            _append(validUTF8: UnsafeBufferPointer(start: pointer, count: 1))
        }
    }

    /// Appends U+FFFD (`EF BF BD`).
    internal mutating func _appendReplacementCharacter() {
        _append(validByte: 0xEF)
        _append(validByte: 0xBF)
        _append(validByte: 0xBD)
    }
}
