# Status

- **Current milestone:** M3 (Connection handling) — next.
- **Last done:** M3 — pipelined split-at-every-byte test added (spans now accumulate across accept calls); 64 tests green, DIAG 266/266, pushed ec92d8d. M3 remaining: close the milestone (final full check). — spans carry bytes (decision 0004), a high-level
  `MessageParser` (decision 0005), `pauseCallback` made internal. 266/266 llhttp
  cases pass; 56 tests green.
- **Next step:** M3 — verify the milestone done-when; then M4 (Serializer). `Connection: close`, pipelined requests,
  `Expect: 100-continue`, and the upgrade handoff.
- **Blocked on:** nothing.

## Needs the Maintainer

- Nothing yet.

## Log
- 2026-12-08: M3 pipelined split-at-every-byte test; spans accumulate across chunk accepts; 64 tests green, DIAG 266/266, pushed ec92d8d
- 2026-12-08: M3 Expect: 100-continue — expectContinue/hundredContinueBytes; 63 tests green, DIAG 266/266, pushed dbed264
- 2026-12-08: M3 upgrade handoff — upgraded/upgradeRemaining(); 61 tests green, DIAG 266/266, pushed acccc20
- 2026-12-08: M3 keep-alive/close — Message.shouldKeepAlive/closeRequested; 60 tests green, DIAG 266/266, pushed 0a4187d
- 2026-12-08: M3 pipelined requests in one input stream — MessageParser.nextMessage() drains completed messages across reset; 57 tests green, DIAG 266/266, pushed ee31031

- 2026-12-07: M2 closed — pauseCallback internal; STATUS updated.
- 2026-12-07: spans carry bytes (decision 0004); 266/266 conformance green.
- 2026-12-07: high-level MessageParser (decision 0005); 56 tests green.
- 2026-12-08: llhttp cases 266 of 266 (from 69); transpiler, converter, and
  pause fixes; chunk-split test added; llhttp license in THIRD_PARTY_NOTICES.md.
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
