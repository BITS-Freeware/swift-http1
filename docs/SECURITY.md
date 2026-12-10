# Security

`swift-http1` parses HTTP/1.1 messages using a port of llhttp (strict defaults).

## Decoding strictness

Parsing is strict by default. The `ParserOptions.strict` option turns on
`.limits` (`Limits.strict`) in addition to llhttp's rejection of malformed
input: no unmatched CR/LF, no duplicate Content-Length, no obs-fold, no
duplicate/contradictory Transfer-Encoding, and no chunk-size overflow.

## Limits

`Limits.strict` provides:

- 8192-byte maximum start-line length
- 100 header fields per message
- 32 KiB maximum header block size
- 1024-byte maximum chunk extension size
- 16 MiB maximum total message size

Pass `ParserOptions(limits: yourCustomLimits)` to override any of these.

## Request-smuggling patterns rejected

Each pattern below is covered by `Tests/HTTP1Tests/SmugglingTests.swift` and
tested against `ParserOptions.strict`.

- Duplicate `Content-Length` — rejected by llhttp. (`testDuplicateContentLength`)
- `Content-Length` combined with `Transfer-Encoding` (CL+TE) — rejected. (`testContentLengthAndTransferEncoding`)
- Duplicate `Transfer-Encoding` — rejected. (`testDuplicateTransferEncoding`)
- `Transfer-Encoding` followed by `Content-Length` (TE+CL) — rejected. (`testTransferEncodingThenContentLength`)
- Obs-fold (header line continuation) — rejected. (`testObsFoldRejected`)
- Bare LF or bare CR in place of CRLF — rejected. (`testBareLfRejected`, `testBareCrRejected`)
- Chunk-size overflow — rejected. (`testChunkSizeOverflow`)
- Empty request line — rejected. (`testEmptyRequestLine`)
- Header without a colon — rejected. (`testHeaderWithoutColon`)

### `Content-Length` value smuggling

A `Content-Length` value must be a single non-negative integer. Anything else
is rejected:

- A sign (`+5`, `-5`) — rejected. (`testContentLengthWithSign`)
- An inner space (`1 0`) — rejected. (`testContentLengthWithInnerSpace`)
- A list (`10, 10`) — rejected. (`testContentLengthList`)
- A plain integer is the only accepted form. (`testContentLengthPlainIntegerAccepted`)

### `Transfer-Encoding` value smuggling

A `Transfer-Encoding` value must be a list of known tokens with `chunked`
last. Anything else is rejected:

- An unknown token (`xchunked`) — rejected. (`testTransferEncodingUnknownToken`)
- `chunked, identity` (chunked not last) — rejected. (`testTransferEncodingChunkedIdentity`)
- `chunked, gzip` (chunked not last) — rejected. (`testTransferEncodingChunkedNotLast`)
- A space before the colon — rejected. (`testTransferEncodingSpaceBeforeColon`)
- A tab before the colon — rejected. (`testTransferEncodingTabBeforeColon`)
- Duplicated `Transfer-Encoding` headers — rejected. (`testTransferEncodingDuplicatedHeaders`)

Valid forms that must be accepted:

- `identity, chunked` (chunked last). (`testTransferEncodingIdentityChunkedAccepted`)
- OWS around the value (a leading tab). (`testTransferEncodingTabInValueAccepted`)
- `gzip` then `chunked` (chunked last). (`testTransferEncodingGzipChunkedAccepted`)

## Fuzz testing

`Tests/HTTP1Tests/FuzzTests.swift` feeds seeded random bytes (100,000 inputs
in full mode, 5,000 in `scripts/check.sh`) to the parser. Every input either
parses or fails with an error event / limit violation — never a crash or a
hang.
