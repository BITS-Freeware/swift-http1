# 0001 — Conformance oracle: llhttp log lines as the event model

## Context

The ROADMAP names llhttp's test suite as the conformance oracle: every converted
case's input must produce its listed events, or fail where the case says it
fails. llhttp's markdown cases record a fine-grained log (message begin, each
span with its byte offset and length, each `* complete` event, headers complete
with method/version/flags/content_length, chunk events, body spans, errors with
code and reason, and pause/reset/skip-body/finish markers). A high-level event
API (start line, header field, body data, message end) does not map 1:1 to that
log, so the parser must be able to emit the fine-grained events to be checked
against the oracle.

## Decision

- The parser is a push parser that emits fine-grained events matching llhttp's
  log lines 1:1. The public high-level API (start line, header field, body data,
  trailers, message end) is a convenience layer built on top, introduced in M2.
- The event model and the log-line formatter live in the `HTTP1` library
  (`Sources/HTTP1/Event.swift`), because the event API is public (M2) and the
  formatter is needed to compare against the oracle.
- The conformance harness (case loading, comparison, expected-failures
  enforcement) lives in the test target (`Tests/HTTP1Tests/`), because it is
  test-only.
- `expected-failures.txt` lists case ids that are expected to fail for now. The
  harness fails if a listed case starts passing (so the list only ever shrinks)
  and if an unlisted case fails. It never skips a case silently.
- The M0 parser is a stub that emits no events and reports an unsafe finish
  state, so every case fails and is listed in `expected-failures.txt`. The real
  parser is built in M1–M2.

## Consequences

- The event model is fixed early; M1–M2 must fill it faithfully.
- The log formatter must reproduce llhttp's exact line format (offsets, spans,
  flags, error codes/reasons) or the oracle comparison is meaningless.
- `expected-failures.txt` starts with all 266 cases and shrinks as the parser
  is built.
