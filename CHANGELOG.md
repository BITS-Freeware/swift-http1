# Changelog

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
