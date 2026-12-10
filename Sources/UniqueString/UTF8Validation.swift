//===----------------------------------------------------------------------===//
//
// UTF-8 validation and maximal-subpart error ranges.
//
// The scanner is a UTF-8-only port of the standard library's
// `StringUTF8Validation.swift`: it validates the byte stream and reports the
// range an ill-formed subsequence occupies, so `UniqueString(decoding:)`
// replaces exactly the same bytes with U+FFFD as `String(decoding:as:)` does.
//
//===----------------------------------------------------------------------===//

internal enum _UTF8Validation {
    case success(isASCII: Bool)
    case error(Range<Int>)
}

@inline(__always)
private func _isContinuation(_ byte: UInt8) -> Bool {
    byte & 0xC0 == 0x80
}

@inline(__always)
private func _isMultiByteLeading(_ byte: UInt8) -> Bool {
    (0xC2...0xF4).contains(byte)
}

internal func _validateUTF8(_ input: UnsafeBufferPointer<UInt8>) -> _UTF8Validation {
    let count = input.count
    var index = 0
    var lastValidIndex = 0
    var isASCII = true

    @inline(__always)
    func continuation(at i: Int) -> Bool {
        i < count && _isContinuation(input[i])
    }

    while index < count {
        let first = input[index]
        if first < 0x80 {
            index += 1
            lastValidIndex = index
            continue
        }

        isASCII = false

        switch first {
        case 0xC2...0xDF:
            guard continuation(at: index + 1) else {
                return .error(_invalidRange(input, from: lastValidIndex))
            }
            index += 2
        case 0xE0:
            guard index + 2 < count,
                (0xA0...0xBF).contains(input[index + 1]),
                _isContinuation(input[index + 2]) else {
                return .error(_invalidRange(input, from: lastValidIndex))
            }
            index += 3
        case 0xE1...0xEC, 0xEE...0xEF:
            guard index + 2 < count,
                _isContinuation(input[index + 1]),
                _isContinuation(input[index + 2]) else {
                return .error(_invalidRange(input, from: lastValidIndex))
            }
            index += 3
        case 0xED:
            guard index + 2 < count,
                (0x80...0x9F).contains(input[index + 1]),
                _isContinuation(input[index + 2]) else {
                return .error(_invalidRange(input, from: lastValidIndex))
            }
            index += 3
        case 0xF0:
            guard index + 3 < count,
                (0x90...0xBF).contains(input[index + 1]),
                _isContinuation(input[index + 2]),
                _isContinuation(input[index + 3]) else {
                return .error(_invalidRange(input, from: lastValidIndex))
            }
            index += 4
        case 0xF1...0xF3:
            guard index + 3 < count,
                _isContinuation(input[index + 1]),
                _isContinuation(input[index + 2]),
                _isContinuation(input[index + 3]) else {
                return .error(_invalidRange(input, from: lastValidIndex))
            }
            index += 4
        case 0xF4:
            guard index + 3 < count,
                (0x80...0x8F).contains(input[index + 1]),
                _isContinuation(input[index + 2]),
                _isContinuation(input[index + 3]) else {
                return .error(_invalidRange(input, from: lastValidIndex))
            }
            index += 4
        default:
            return .error(_invalidRange(input, from: lastValidIndex))
        }

        lastValidIndex = index
    }

    return .success(isASCII: isASCII)
}

/// The range replaced by a single U+FFFD.
///
/// This is the Unicode "maximal subpart" of an ill-formed subsequence, as
/// computed by the standard library (including its historical narrowing
/// rules for overlong and surrogate encodings).
private func _invalidRange(
    _ input: UnsafeBufferPointer<UInt8>,
    from start: Int
) -> Range<Int> {
    let count = input.count
    var endIndex = start
    var index = start + 1
    while index < count, _isContinuation(input[index]) {
        endIndex += 1
        if endIndex - start >= 3 {
            break
        }
        index += 1
    }

    var reversePacked: UInt32 = 0
    if endIndex - start >= 2 {
        reversePacked |= UInt32(input[start + 2])
        reversePacked <<= 8
    }
    if endIndex - start >= 1 {
        reversePacked |= UInt32(input[start + 1])
        reversePacked <<= 8
    }
    reversePacked |= UInt32(input[start])

    return start..<(start + _legacyInvalidLength(reversePacked))
}

/// Length of an ill-formed subsequence from the first three bytes packed in
/// reverse order. Ported verbatim from the standard library so that repair
/// matches `String(decoding:as:)`.
private func _legacyInvalidLength(_ packed: UInt32) -> Int {
    if packed & 0b0__1100_0000__1111_0000 == 0b0__1000_0000__1110_0000 {
        // 2-byte prefix of 3-byte sequence. The top 5 bits of the decoded
        // result must be nonzero and not a surrogate.
        let top5Bits = packed & 0b0__0010_0000__0000_1111
        if top5Bits != 0 && top5Bits != 0b0__0010_0000__0000_1101 {
            return 2
        }
    } else if packed & 0b0__1100_0000__1111_1000 == 0b0__1000_0000__1111_0000 {
        // Prefix of 4-byte sequence. The top 5 bits of the decoded result
        // must be nonzero and no greater than 0b0__0100_0000.
        let top5bits = UInt16(packed & 0b0__0011_0000__0000_0111)
        if top5bits != 0 && top5bits.byteSwapped <= 0b0__0000_0100__0000_0000 {
            return packed & 0b0__1100_0000__0000_0000__0000_0000
                == 0b0__1000_0000__0000_0000__0000_0000 ? 3 : 2
        }
    }
    return 1
}
