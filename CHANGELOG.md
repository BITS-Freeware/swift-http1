# Changelog

## v0.1.1 — 2026-12-10

Test-strengthening release. The M3, M4, and M5 "Done when" lines were met only
by tests weaker than the line; this release fixes the tests and whatever they
exposed.

- `RequestTarget.validate` now mirrors the strict parser's method-dependent URL
  entry (CONNECT → whole target as server; other methods → `*`/`/`/alpha→`://`),
  so the serializer no longer refuses six valid targets.
- Serializer framing validation mirrors the strict parser (duplicate
  `Content-Length`, `Content-Length`+`Transfer-Encoding`, empty
  `Transfer-Encoding`, multiple `Transfer-Encoding` headers allowed when the
  last token of the last header is `chunked`, bodiless 1xx/204/304 skip the
  body).
- `Message.finished` now means "this message completed" (set on
  `.messageComplete`); the stream state is separate, and `nextMessage()` skips
  an incomplete last message.
- `testValidCasesRoundTrip` and `testSeededRandomRoundTrip` now compare the
  whole message (start line, version, every header/trailer name and value in
  order, body) and generate chunked/`Content-Length` bodies, trailers,
  HTTP/1.0 and 1.1, 1xx/204/304 responses, empty and space-containing header
  values, and repeated field names.
- Pipelined test now uses pipelines of three messages with `Content-Length` and
  chunked bodies, for requests and responses, split at every byte and every
  pair of positions.
- `docs/SECURITY.md` lists each smuggling pattern with its test name, and
  `SmugglingTests` covers `Content-Length` values with a sign, inner space, or
  a list, and `Transfer-Encoding` values with an unknown token, `chunked` not
  last, a space or tab before the colon, and duplicated headers.

## v0.1.0 — 2026-12-08

First public release.

- Incremental HTTP/1.1 parser built on llhttp, generated from the vendored
  state machine; strict defaults that block request smuggling, with configurable
  limits and a `strict` mode.
- High-level `MessageParser` with pipelined `nextMessage()`, upgrade handoff
  (`upgraded` / `upgradeRemaining()`) and whole-message access (`message()`).
- `Parser` emits fine-grained events (start line, spans, headers, body, chunks)
  matching llhttp's log format.
- Serializer with full framing validation (no duplicate/conflicting framing,
  matching Content-Length, no caller-supplied framing) and trailer support.
- `Limits` / `ParserOptions(limits:)` for start-line, header, chunk-extension
  and total-message caps, plus `ParserOptions.strict`.
- Benchmark harness (`benchmarks/main.swift`) and `docs/PERF.md`.
- `docs/SECURITY.md` — strictness rules and limits.
