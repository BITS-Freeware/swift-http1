# Status

- **Current milestone:** M1 (Start lines and header fields) — done.
- **Last done:** M1 — start lines, header fields, `Fields` type (2026-12-05).
- **Next step:** M2 — bodies and framing (chunked, content-length, trailers).
- **Blocked on:** nothing.

## Needs the Maintainer

- Nothing yet.

## Log

- 2026-12-04: repository set up with README, AGENTS, ROADMAP and STATUS.
- 2026-12-04: M0 done — stub parser, event/log types, llhttp conformance
  harness (266 cases, all expected-failures), `scripts/check.sh` green
  locally and on CI (ubuntu + macos).
- 2026-12-05: M1 done — request/status-line parsers, request-target
  validation (origin/absolute/authority/asterisk), header-field parser,
  `Fields` type. 48 tests green (24 start-line, 13 header-field, 9 fields,
  1 smoke, 1 conformance). Covers RFC 9112 §2.3/§3/§4/§5 and RFC 9110 §5.
  CI green (run 47554412448).
