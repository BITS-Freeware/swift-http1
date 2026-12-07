# Status

- **Current milestone:** M2 (Bodies and framing) — started.
- **Last done:** M2 groundwork — transpiler now emits missing top-level helpers
  (`llhttp__before_headers_complete`, `llhttp__after_headers_complete`,
  `llhttp__after_message_complete`, `llhttp_message_needs_eof`, `llhttp_should_keep_alive`);
  one more stale expected-failure entry removed (204 status now passes). Conformance
  harness green with 197 entries remaining.
- **Next step:** M2 — wire the transpiled state machine into the parser and
  drive the conformance cases; bodies/framing (chunked, content-length,
  trailers).
- **Blocked on:** nothing.

## Needs the Maintainer

- Nothing yet.

## Log

- 2026-12-07: M2 groundwork — transpiler now emits the missing top-level helpers;
  204-status case passes; conformance green with 197 expected-failure entries left
  (down from 198).

- 2026-12-04: repository set up with README, AGENTS, ROADMAP and STATUS.
- 2026-12-04: M0 done — stub parser, event/log types, llhttp conformance
  harness (266 cases, all expected-failures), `scripts/check.sh` green
  locally and on CI (ubuntu + macos).
- 2026-12-05: M1 done — request/status-line parsers, request-target
  validation (origin/absolute/authority/asterisk), header-field parser,
  `Fields` type. 48 tests green (24 start-line, 13 header-field, 9 fields,
  1 smoke, 1 conformance). Covers RFC 9112 §2.3/§3/§4/§5 and RFC 9110 §5.
  CI green (run 47554412448).
- 2026-12-05: M2 groundwork — event model + log formatter extended (span CR/LF
  splitting, headers-complete kind), llhttp state-machine transpiler added
  (599 states, 60 blobs, 16 tables; lenient-flag bits parsed per variant).
