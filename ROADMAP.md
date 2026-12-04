# Roadmap

Goal: `swift-http1` 0.1.0, a dependency-free Swift library (5.10+, macOS 13+, iOS 16+, Linux) that parses and serializes HTTP/1.1 messages exactly as RFC 9112 (HTTP/1.1) and the message parts of RFC 9110 (HTTP Semantics) define them. It is a message layer only: no sockets, TLS, client or server.

Fixed choices: Swift Package Manager only; one library product, `HTTP1`; no dependencies outside the Swift standard library and Foundation; MIT license; `scripts/check.sh` runs exactly what CI runs (`ubuntu-latest` and `macos-latest`, free on public repositories). The parser is a push parser: bytes go in as they arrive, in chunks of any size, and events come out (start line, each header field, body data, trailers, message end), so a message never has to be buffered whole. Strict mode is the default and rejects everything RFC 9112 says a recipient must reject or may reject for safety (bare CR, obs-fold, whitespace before the colon, conflicting or invalid `Content-Length`, `Transfer-Encoding` with `Content-Length`, `Transfer-Encoding` where `chunked` is not last, invalid chunk sizes); a lenient mode accepts only the forms RFC 9112 allows a recipient to accept, each behind its own option. Configurable limits on start-line length, header count, header size, chunk-extension size and total size.

Oracles:
- llhttp's test suite (github.com/nodejs/llhttp, `test/request/` and `test/response/` markdown files, MIT): every case converted once by a script in `scripts/` into JSON under `Tests/Conformance/llhttp/` with a `SOURCE.md` naming the upstream commit and license, and the script kept so the conversion can be redone. Each case's input must produce its listed events, or fail where the case says it fails (in strict mode; lenient-flag cases map to the matching lenient option).
- Every ABNF rule and every "MUST" and "MUST NOT" for recipients in RFC 9112 and in RFC 9110 sections 5 and 6, written into tests with the section number in each test name.
- Properties: for seeded random messages, `parse(serialize(message)) == message`, and the events are identical however the input is split into chunks (every split point for small messages, seeded random splits for large ones).

## M0: Skeleton and CI
Package `HTTP1`, `scripts/check.sh` (swift build, swift test), `.github/workflows/ci.yml` on `ubuntu-latest` and `macos-latest`, and the converted llhttp cases with their `SOURCE.md`. A test harness that loads every case and runs it. Cases expected to fail for now are listed in `Tests/Conformance/expected-failures.txt`, one case and reason per line, never skipped silently; the harness fails if a listed case starts passing, so the list only ever shrinks.
Done when: `scripts/check.sh` passes locally and on CI.

## M1: Start lines and header fields
Request lines (every method token, origin-form, absolute-form, authority-form for CONNECT, asterisk-form for OPTIONS), status lines, HTTP versions, field names and values with the exact token and field-value grammar, and a `Fields` type that keeps order and duplicates and combines list fields on request.
Done when: unit tests cover every rule in RFC 9112 sections 3 to 5 and RFC 9110 section 5, valid and invalid.

## M2: Bodies and framing
Message body length exactly as RFC 9112 section 6.3 orders the rules (HEAD and 1xx, 204 and 304 responses, CONNECT 2xx, Transfer-Encoding, Content-Length, read until close for responses), chunked transfer coding with chunk extensions and trailers, and the incremental event API.
Done when: every llhttp case passes in strict mode and `expected-failures.txt` is empty, and the chunk-split property holds.

## M3: Connection handling
Keep-alive and `Connection: close` for each HTTP version, pipelined requests in one input stream, `Expect: 100-continue`, and the upgrade handoff (the parser stops at the end of the headers and hands back the remaining bytes).
Done when: tests cover each case, including several pipelined messages split at every byte.

## M4: Serializer
Write requests and responses with correct framing chosen from the body (Content-Length when known, chunked otherwise), trailers, and validation that refuses to write a message the strict parser would reject.
Done when: the round-trip property holds for 10,000 seeded random messages, and the serializer's output for every llhttp case that is a valid message parses back to the same events.

## M5: Safety
The limits from Fixed choices, a seeded fuzz test (at least 100,000 inputs in the full mode, 5,000 in `scripts/check.sh`) that every input either parses or fails with an error, never a crash or a hang, and a written list of request-smuggling patterns (CL.TE, TE.CL, TE.TE variants, duplicate Content-Length, obs-fold tricks, bare LF and CR, chunk-size overflow) each with a test showing strict mode rejects it.
Done when: the fuzz test and every smuggling test pass, and `docs/SECURITY.md` lists the patterns with their tests.

## M6: Performance
A benchmark (parse and serialize 1,000,000 typical requests and 100,000 chunked responses; record the throughput in `docs/PERF.md`) with a quick mode in `scripts/check.sh`.
Done when: the benchmark runs in `scripts/check.sh` and `docs/PERF.md` records the numbers.

## M7: Documentation and 0.1.0
README API guide with examples verified against the real API by a test, `CHANGELOG.md`, and tag `v0.1.0`.
Done when: the tag is pushed on a commit whose CI is green on both platforms. Then list "Move to BITS-Freeware" under Needs the Maintainer.
