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

- Duplicate `Content-Length` — rejected by llhttp.
- `Content-Length` combined with `Transfer-Encoding` (CL+TE) — rejected.
- Duplicate `Transfer-Encoding` — rejected.
- `Transfer-Encoding` followed by `Content-Length` (TE+CL) — rejected.
- Obs-fold (header line continuation) — rejected.
- Bare LF or bare CR in place of CRLF — rejected.
- Chunk-size overflow — rejected.
- Empty request line — rejected.
- Header without a colon — rejected.

## Fuzz testing

`Tests/HTTP1Tests/FuzzTests.swift` feeds seeded random bytes (100,000 inputs
in full mode, 5,000 in `scripts/check.sh`) to the parser. Every input either
parses or fails with an error event / limit violation — never a crash or a
hang.
