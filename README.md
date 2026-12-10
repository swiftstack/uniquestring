# UniqueString

A UTF-8-only, noncopyable string for Embedded Swift.

- `~Copyable`: unique storage, no reference counting, no copy-on-write.
- Short strings are stored inline using the same representation as the
  standard library's small `String` (two machine words, discriminator byte,
  15 code units on 64-bit targets).
- Longer strings are backed by `UniqueArray<UInt8>`.
- Only UTF-8 is supported: `UniqueString(decoding:)` is
  `String(decoding:as: UTF8.self)` without the encoding parameter.

## Usage

```swift
import UniqueString

var string = UniqueString(decoding: [0x68, 0x65, 0x6C, 0x6C, 0x6F])
string.append(Unicode.Scalar("!"))
string.withUTF8 { print(String(decoding: $0, as: UTF8.self)) }
```
