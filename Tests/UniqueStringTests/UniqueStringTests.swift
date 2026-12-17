import Testing
@testable import UniqueString

private func codeUnits(_ string: borrowing UniqueString) -> [UInt8] {
    string.withUTF8 { Array($0) }
}

private func hashValue(_ string: borrowing UniqueString) -> Int {
    var hasher = Hasher()
    string.hash(into: &hasher)
    return hasher.finalize()
}

private struct NonContiguousBytes: Collection {
    var storage: [UInt8]

    var startIndex: Int { storage.startIndex }
    var endIndex: Int { storage.endIndex }

    subscript(position: Int) -> UInt8 { storage[position] }

    func index(after index: Int) -> Int {
        storage.index(after: index)
    }
}

// Swift Testing's `#expect` requires its operands to be Copyable, so every
// UniqueString operation is evaluated into a plain value first.

@Test("Empty")
func empty() {
    let string = UniqueString()
    let isEmpty = string.isEmpty
    let count = string.utf8Count
    let isASCII = string.isASCII
    let isSmall = string.isSmall
    let units = codeUnits(string)
    #expect(isEmpty)
    #expect(count == 0)
    #expect(isASCII)
    #expect(isSmall)
    #expect(units.isEmpty)
}

@Test("Short ASCII stays inline")
func shortASCII() {
    let string = UniqueString(decoding: Array("hello".utf8))
    let isSmall = string.isSmall
    let isASCII = string.isASCII
    let count = string.utf8Count
    let units = codeUnits(string)
    #expect(isSmall)
    #expect(isASCII)
    #expect(count == 5)
    #expect(units == Array("hello".utf8))
}

@Test("Explicit literal initializer")
func explicitLiteral() {
    let short = UniqueString("hello")
    let long = UniqueString("a literal longer than the inline capacity")
    let shortUnits = codeUnits(short)
    let longUnits = codeUnits(long)
    #expect(shortUnits == Array("hello".utf8))
    #expect(longUnits == Array("a literal longer than the inline capacity".utf8))
}

private enum StaticKey {
    static let value = UniqueString("static key")
}

@Test("Static key can be borrowed")
func staticKey() {
    let count = borrowCount(StaticKey.value)
    #expect(count == 10)
}

private func borrowCount(_ string: borrowing UniqueString) -> Int {
    string.utf8Count
}

@Test("Short non-ASCII stays inline")
func shortNonASCII() {
    let expected = Array("héllo".utf8)
    let string = UniqueString(decoding: expected)
    let isSmall = string.isSmall
    let isASCII = string.isASCII
    let count = string.utf8Count
    let units = codeUnits(string)
    #expect(isSmall)
    #expect(!isASCII)
    #expect(count == expected.count)
    #expect(units == expected)
}

@Test("Inline capacity boundary")
func inlineCapacityBoundary() {
    var string = UniqueString(decoding: Array(repeating: UInt8(ascii: "a"), count: 15))
    let isSmallBefore = string.isSmall
    let countBefore = string.utf8Count
    #expect(isSmallBefore)
    #expect(countBefore == 15)

    string.append(decoding: [UInt8(ascii: "b")])
    let isSmallAfter = string.isSmall
    let countAfter = string.utf8Count
    let units = codeUnits(string)
    #expect(!isSmallAfter)
    #expect(countAfter == 16)
    #expect(units == Array(repeating: UInt8(ascii: "a"), count: 15) + [UInt8(ascii: "b")])
}

@Test("Long string uses heap storage")
func longString() {
    let expected = Array("The quick brown fox jumps over the lazy dog".utf8)
    let string = UniqueString(decoding: expected)
    let isSmall = string.isSmall
    let isASCII = string.isASCII
    let count = string.utf8Count
    let units = codeUnits(string)
    #expect(!isSmall)
    #expect(isASCII)
    #expect(count == expected.count)
    #expect(units == expected)
}

@Test("Decoding repairs ill-formed UTF-8 like String")
func decodingRepairs() {
    let cases: [[UInt8]] = [
        [0x61, 0xFF, 0x62],
        [0xED, 0xA0, 0x80],             // surrogate
        [0xF0, 0x80, 0x80, 0x80],       // overlong
        [0xC0, 0xAF],                  // overlong
        [0xF5, 0x80],                  // out of range
        [0xE2, 0x82],                  // truncated
        [0x80, 0x80],                  // lone continuations
        [0xE2, 0x82, 0xAC],             // valid euro sign
        [0xF0, 0x9F, 0x98, 0x80],       // valid emoji
        [],
    ]
    for bytes in cases {
        let string = UniqueString(decoding: bytes)
        let expected = String(decoding: bytes, as: UTF8.self)
        let equal = string == expected
        #expect(equal)
    }
}

@Test("Decoding fuzz matches String")
func decodingFuzz() {
    var state: UInt64 = 0x1234_5678_9ABC_DEF0
    func nextByte() -> UInt8 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return UInt8(truncatingIfNeeded: state >> 33)
    }

    for length in 0...80 {
        for _ in 0..<8 {
            var bytes = [UInt8]()
            bytes.reserveCapacity(length)
            for _ in 0..<length {
                bytes.append(nextByte())
            }
            let string = UniqueString(decoding: bytes)
            let expected = String(decoding: bytes, as: UTF8.self)
            let equal = string == expected
            #expect(equal)
        }
    }
}

@Test("Decoding a non-contiguous collection")
func decodingNonContiguous() {
    let expected = Array("héllo wörld".utf8)
    let string = UniqueString(decoding: NonContiguousBytes(storage: expected))
    let units = codeUnits(string)
    #expect(units == expected)
}

@Test("Appending across the inline boundary")
func appendAcrossBoundary() {
    var string = UniqueString(decoding: Array("0123456789abcde".utf8))
    let isSmallBefore = string.isSmall
    #expect(isSmallBefore)

    string.append(decoding: Array("fghij".utf8))
    let isSmallAfter = string.isSmall
    let units = codeUnits(string)
    #expect(!isSmallAfter)
    #expect(units == Array("0123456789abcdefghij".utf8))
}

@Test("Appending another string")
func appendString() {
    var first = UniqueString(decoding: Array("héllo ".utf8))
    let second = UniqueString(decoding: Array("wörld".utf8))
    first.append(second)
    let equal = first == "héllo wörld"
    #expect(equal)
}

@Test("Appending a scalar")
func appendScalar() {
    var string = UniqueString()
    string.append(Unicode.Scalar("A"))
    string.append(Unicode.Scalar("é"))
    string.append(Unicode.Scalar("😀"))
    let equal = string == "Aé😀"
    #expect(equal)
}

@Test("Reserve capacity")
func reserveCapacity() {
    var string = UniqueString(decoding: Array("abc".utf8))
    string.reserveCapacity(15)
    let isSmallAfterSmallReserve = string.isSmall
    #expect(isSmallAfterSmallReserve)

    string.reserveCapacity(16)
    let isSmallAfterLargeReserve = string.isSmall
    let units = codeUnits(string)
    #expect(!isSmallAfterLargeReserve)
    #expect(units == Array("abc".utf8))
}

@Test("Remove all")
func removeAll() {
    var string = UniqueString(decoding: Array("0123456789abcdef".utf8))
    let isSmallBefore = string.isSmall
    #expect(!isSmallBefore)

    string.removeAll(keepingCapacity: true)
    let isEmptyKeepingCapacity = string.isEmpty
    let isSmallKeepingCapacity = string.isSmall
    let unitsKeepingCapacity = codeUnits(string)
    #expect(isEmptyKeepingCapacity)
    #expect(!isSmallKeepingCapacity)
    #expect(unitsKeepingCapacity.isEmpty)

    string.append(decoding: Array("abc".utf8))
    let unitsAfterAppend = codeUnits(string)
    #expect(unitsAfterAppend == Array("abc".utf8))

    string.removeAll()
    let isEmptyAfterRemoval = string.isEmpty
    let isSmallAfterRemoval = string.isSmall
    #expect(isEmptyAfterRemoval)
    #expect(isSmallAfterRemoval)
}

@Test("Clone is independent")
func clone() {
    let original = UniqueString(decoding: Array("0123456789abcdef".utf8))
    var copy = original.clone()

    let equalAfterClone = original.equals(copy)
    #expect(equalAfterClone)

    copy.append(decoding: Array("ghi".utf8))
    let equalAfterAppend = original.equals(copy)
    let originalCount = original.utf8Count
    let copyCount = copy.utf8Count
    #expect(!equalAfterAppend)
    #expect(originalCount == 16)
    #expect(copyCount == 19)

    var emptied = original.clone()
    emptied.removeAll()
    let emptiedIsEmpty = emptied.isEmpty
    let copyCountAfterEmptying = copy.utf8Count
    #expect(emptiedIsEmpty)
    #expect(copyCountAfterEmptying == 19)
}

@Test("Equality and hashing")
func equalityAndHashing() {
    let small = UniqueString(decoding: Array("héllo".utf8))
    let smallCopy = UniqueString(decoding: Array("héllo".utf8))
    let large = UniqueString(decoding: Array("héllo wörld".utf8))

    let equalCopy = small.equals(smallCopy)
    let equalLarge = small.equals(large)
    let hashCopy = hashValue(small) == hashValue(smallCopy)
    #expect(equalCopy)
    #expect(!equalLarge)
    #expect(hashCopy)

    // Same contents, different storage paths.
    var grown = UniqueString(decoding: Array("héllo".utf8))
    grown.reserveCapacity(64)
    let isSmall = grown.isSmall
    let equalGrown = small.equals(grown)
    let hashGrown = hashValue(small) == hashValue(grown)
    #expect(!isSmall)
    #expect(equalGrown)
    #expect(hashGrown)
}

@Test("Comparison with String and StaticString")
func stringComparisons() {
    let string = UniqueString("hello")
    let sameString: String = "hello"
    let otherString: String = "hell"
    let sameStatic: StaticString = "hello"
    let otherStatic: StaticString = "hell"

    let stringEqual = string == sameString
    let stringEqualReverse = sameString == string
    let stringDifferent = string == otherString
    let stringDifferentReverse = otherString == string
    let staticEqual = string == sameStatic
    let staticEqualReverse = sameStatic == string
    let staticDifferent = string == otherStatic
    let staticDifferentReverse = otherStatic == string
    let literalEqual = string == "hello"
    let literalEqualReverse = "hello" == string

    #expect(stringEqual)
    #expect(stringEqualReverse)
    #expect(!stringDifferent)
    #expect(!stringDifferentReverse)
    #expect(staticEqual)
    #expect(staticEqualReverse)
    #expect(!staticDifferent)
    #expect(!staticDifferentReverse)
    #expect(literalEqual)
    #expect(literalEqualReverse)
}
