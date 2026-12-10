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

### How to do M2

Status on 2026-12-08: all 266 llhttp cases pass (69 did before these fixes), `expected-failures.txt` is empty, and `ChunkSplitTests` checks the chunk-split property on every case llhttp itself scans. Every failure had a cause in our tooling, not in llhttp's rules. Decision 0003 has the details.

| Cause, in the order fixed | Cases it fixed | Fixed in |
| --- | --- | --- |
| The transpiler stopped before running states that consume no input at the end of the buffer, dropped `match` in switch defaults and lookups, misread C escapes such as `'\r'`, missed the three lowercasing switches, and did not move `p` to the end in `consume_content_length` | 106 | `scripts/transpile-llhttp.py` |
| The fixture converter kept one extra CRLF at the end of every input (it removed the fence's leading newline instead of the block's trailing one) | 45 | `scripts/convert-llhttp.py` |
| A callback pause returned before the callback ran, so its event was lost, and the two chunk-extension pause modes named the wrong callback | 22 | transpiler `invoke`, `ConformanceTests.callbackName` |
| The upgrade pause (code 22) was logged as `pause`; llhttp's runner reports it as an error | 15 | transpiler pause states |
| Empty spans were not logged (`len=0 span[...]=""`) | 7 | transpiler `spanEmit` |
| A pause at the very end of the input did not resume, so `message complete` after the last chunk was lost | 2 | `Parser.accept` |
| Open spans were closed at the end of each `accept`, and offsets restarted at 0 in each chunk (found by the chunk-split test) | (split only) | transpiler `execute`, `Parser.accept` |

Rules for the rest of the work:
- Never edit `Sources/HTTP1/LLMachine.swift` by hand. Fix `scripts/transpile-llhttp.py`, then regenerate it from llhttp's `release` branch `src/llhttp.c` (decision 0003 records the file's SHA-256).
- To see what fails, run `swift test --filter ConfDiagTests`. It prints the pass count and the first differing lines of every failing case.

What is left, in order (one pull request each):
1. **Spans carry bytes.** `Event.span` holds a `String`, so body bytes that are not UTF-8, and a multibyte character split across two chunks, are lost. Give the span its bytes (`[UInt8]`), and make `LogFormatter` decode them for the log line only. Test: a binary body and a split `ü` come through byte for byte. Then the cases `130-extended-characters`, `131-255-ascii-in-header-value` and `250-non-ascii-in-status-line` pass `ChunkSplitTests` too, even though llhttp marks them `noScan`; add them to that test. The other `noScan` cases end in an error, and there llhttp also reports the span piece before the chunk boundary, so they stay out.
2. **The high-level API from decision 0001.** A `MessageParser` on top of `Parser` that emits the request or response head (method or status, target, version, `Fields`), body data as bytes, trailers as `Fields`, and the end of the message. Test it on the llhttp cases and with every split point.
3. **Close M2.** Make `pauseCallback` internal (it exists for the llhttp tests only), update STATUS, and start M3.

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

## M8: Close the gaps, 0.1.1
A review of 0.1.0 against the Done when lines found that three of them are met only by tests weaker than the line. This milestone fixes the tests first, then whatever they expose.
- **M4, valid llhttp cases.** `testValidCasesRoundTrip` compares only the body, the header names, and the trailer count. It reads a pipeline with `message()`, which returns the last message's state, and it drops every case the serializer refuses: 17 of 112, listed below. Rewrite it to feed each case in strict mode, take every message with `nextMessage()`, serialize each one, parse the concatenated output, and compare the whole event list: method or status, target or reason, version, every header and trailer name and value in order (only `Content-Length` and `Transfer-Encoding` may differ), and the body. Count a case as skipped only when the strict parser rejects it. The serializer must then write every message the strict parser accepts, so fix the 17: `041`, `043`, `082`, `087`, `112`, `155`, `156`, `167`, `171`, `174`, `180`, `182`, `196`, `199`, `210`, `218`, and `233` (run the test to see each one's error). Where the right answer is that the strict parser should reject a case instead, record that in a decision with the RFC 9112 or RFC 9110 section.
- **M4, random messages.** `testSeededRandomRoundTrip` makes only bodies under 32 bytes with no framing choice, no trailers, and six fixed header values, and compares only the body and the start line. Generate chunked and `Content-Length` bodies (including empty and multi-chunk ones), trailers, HTTP/1.0 and HTTP/1.1, 1xx, 204, and 304 responses and responses to `HEAD`, empty and space-containing header values, and repeated field names. Then compare the whole message.
- **`Message.finished`** is true after `finish()` even when the last message stopped mid-body, and `message()` mixes in state from earlier messages in a pipeline. Make `finished` mean that this message completed, keep the stream state separate, and test both.
- **M3.** The pipelined test splits two bodiless requests once. Add pipelines of at least three messages with `Content-Length` and chunked bodies, for requests and for responses, split at every byte and at every pair of positions for short inputs.
- **M5.** `docs/SECURITY.md` lists the patterns but not their tests, and it has no TE.TE variants. Add obfuscated `Transfer-Encoding` values (`xchunked`, `chunked, identity`, `chunked` that is not last in a request, a space before the colon, tabs, and duplicated headers), `Content-Length` values with a sign, inner spaces, or a list (`10, 10`), and give each pattern its test name in the file.
Done when: every bullet above holds, `scripts/check.sh` and CI pass, `CHANGELOG.md` has a 0.1.1 entry, and the tag `v0.1.1` is pushed on a commit whose CI is green on both platforms. Then list "Move to BITS-Freeware" under Needs the Maintainer again.
