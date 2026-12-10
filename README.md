# swift-http1

HTTP/1.1 messages for Swift: an incremental, allocation-light parser and serializer for requests and responses exactly as RFC 9110 and RFC 9112 define them, with chunked transfer coding, trailers, and strict defaults that block request smuggling. No dependencies. Works on macOS, iOS, and Linux.

The state machine is generated from [llhttp](https://github.com/nodejs/llhttp) (MIT); see `THIRD_PARTY_NOTICES.md` and `docs/decisions/`.

## Install

Add the package to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/BITS-Freeware/swift-http1.git", from: "0.1.1"),
],
```

and link the `HTTP1` product to your target.

```swift
import HTTP1

let message = "HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhello"

// Parse a complete message in one shot.
let parser = MessageParser(type: .response)
_ = parser.accept(Array(message.utf8))
_ = parser.finish()
let m = parser.message()
// m.kind == .response, m.status == 200, m.body == [104, 101, 108, 108, 111]

// Or feed bytes in pieces (a real socket can deliver any chunking).
let p = MessageParser(type: .request)
_ = p.accept(Array(message.utf8.prefix(16)))
_ = p.accept(Array(message.utf8.suffix(message.utf8.count - 16)))
_ = p.finish()
```

## Parsing

### `MessageParser`

The high-level entry point. Feed bytes with `accept(_:)`, call `finish()` when the
input is complete, then `message()` for the parsed `Message`.

```swift
let parser = MessageParser(type: .request, options: .strict)
_ = parser.accept(bytes)          // returns the events produced
_ = parser.finish()               // .safe / .safeWithCallback / .unsafe
let message = parser.message()    // kind, method, target, status, reason,
                                  // versionMajor, versionMinor, headers,
                                  // body, trailers, finished, finishState
```

`Message`:

```swift
public struct Message {
    public let kind: HeaderKind         // .request / .response
    public let method: String?          // requests only
    public let target: String?          // requests only
    public let status: Int?             // responses only
    public let reason: String?          // responses only
    public let versionMajor: Int
    public let versionMinor: Int
    public let headers: Fields          // ordered, duplicates preserved
    public let body: [UInt8]
    public let trailers: Fields?
    public let finished: Bool
    public let finishState: FinishState

    public var closeRequested: Bool     // Connection: close
    public var expectContinue: Bool     // Expect: 100-continue
    public var shouldKeepAlive: Bool    // HTTP/1.1 default: keep-alive
    public static var hundredContinueBytes: [UInt8]
}
```

`Fields` supports `first(_:)`, `all(_:)`, `combined(_:)` and `all`
(ordered list, duplicates preserved).

### Pipelining

A stream carrying several messages is drained with `nextMessage()`:

```swift
let p = MessageParser(type: .request)
_ = p.accept(streamBytes)
_ = p.finish()
while let m = p.nextMessage() {
    // one completed message per call
}
```

### Strict mode and limits

`ParserOptions.strict` turns on safety limits that block request-smuggling
patterns (see `docs/SECURITY.md`):

```swift
let parser = MessageParser(type: .request, options: .strict)
```

The default `ParserOptions()` is lenient (llhttp defaults, no limits).
`ParserOptions(limits: Limits(maxStartLine: 4096, ...))` overrides the limits.
After `accept(_:)`, check `parser.limitReason` for a non-nil limit violation.

### Upgrade handling

When the parser pauses at the end of an upgrade handoff, `upgraded` is true and
`upgradeRemaining()` returns the bytes left in the stream:

```swift
if parser.upgraded {
    let remaining = parser.upgradeRemaining() // body bytes after headers
}
```

### Fine-grained events

`Parser` (the low-level API) emits fine-grained events matching llhttp's log
format; use it to inspect exactly what the parser saw for each input byte:

```swift
let p = Parser(type: .request)
for event in p.accept(bytes) {
    switch event {
    case .messageBegin(let off): break
    case .span(let off, let len, let span, let kind, let bytes): break
    case .headersComplete(let off, let kind, let method, ...): break
    // ...
    }
}
```

## Serializing

`Serializer` converts a `Message` back to wire bytes. It validates everything a
strict parser would reject: start line, header names and values, framing
(no duplicate/conflicting Content-Length and Transfer-Encoding, matching
Content-Length), and trailer names and values.

```swift
import HTTP1

let headers = Fields()
var m = Message(
    kind: .response, method: nil, target: nil,
    status: 200, reason: "OK",
    versionMajor: 1, versionMinor: 1,
    headers: headers, body: Array("hello".utf8),
    trailers: nil, finished: true, finishState: .safe
)
let result = Serializer.serialize(m)   // Result<[UInt8], SerializeError>
```

The serializer drops caller-supplied `content-length` / `transfer-encoding`
headers and re-adds them from the message body, so the output always
round-trips through the parser.

## Threading and streams

Everything is value-type or explicitly stateful per parser; `MessageParser` is
not thread-safe. One `MessageParser` per connection.

## Documentation

- `docs/SECURITY.md` — strictness rules and limits.
- `docs/PERF.md` — benchmark numbers.
- `docs/decisions/` — design decisions.
- `ROADMAP.md` / `STATUS.md` — what is built and where it stands.

License: MIT.
