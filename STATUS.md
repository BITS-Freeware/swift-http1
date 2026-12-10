# Status

- **Current milestone:** M8 (close the gaps, 0.1.1). M0 to M7 are done and v0.1.0 is tagged, but a review found the M3, M4, and M5 tests weaker than their Done when lines.
- **Last done:** M7 — README rewritten (test-verified), CHANGELOG.md added, version 0.1.0, tag v0.1.0 pushed, 99 tests green, DIAG 266/266.
- **M8 progress:** bullet 3 done — `Message.finished` now means "this message completed" (set on `.messageComplete`); `finish()` no longer forces it, so an incomplete last message is not returned by `nextMessage()`. 4 new tests. Also fixed `RequestTarget.validate` to mirror the LLMachine's method-dependent URL entry (CONNECT → whole target as server; other methods → `*`/`/`/alpha routing), which un-refuses the 6 target cases (087, 155, 156, 167, 171, 174). Decision 0007 updated.
- **Next step (M8 bullet 1):** rewrite `testValidCasesRoundTrip` to compare whole messages via `nextMessage()`, then fix the remaining serializer refusals (041, 043, 082, 112, 180, 182, 196, 199, 210, 218, 233).
- **Blocked on:** nothing.

## Needs the Maintainer

- Nothing until M8 is done (the move to BITS-Freeware waits for v0.1.1).

## Log
- 2026-12-10: M8 — `RequestTarget.validate` mirrors the LLMachine's method-dependent URL entry (CONNECT → whole target as server; other methods → `*`/`/`/alpha→`://`); un-refuses 6 target cases; decision 0007 corrected; 104 tests green, DIAG 266/266.
- 2026-12-10: M8 bullet 3 — `Message.finished` = "this message completed" (set on `.messageComplete`); `finish()` no longer forces it; `nextMessage()` skips an incomplete last message; 4 tests; 105 green.
- 2026-12-10: M8 added after a review of 0.1.0 against the M3, M4, and M5 Done when lines.
- 2026-12-08: M7 — README rewritten (test-verified examples via ReadmeTests), CHANGELOG.md added, HTTP1.version bumped to 0.1.0, 99 tests green, DIAG 266/266
- 2026-12-08: M6 — benchmark executable + docs/PERF.md; 91 tests green, DIAG 266/266, quick bench in check.sh
- 2026-12-08: M5 — Limits struct + ParserOptions.strict + LimitChecker wired into MessageParser; 12 smuggling tests + 5k fuzz test added; 91 tests green, DIAG 266/266
- 2026-12-08: M4 — Serializer + body-span accumulation fix; 78 tests green, DIAG 266/266, pushed 3672d38
- 2026-12-08: M3 pipelined split-at-every-byte test; spans accumulate across chunk accepts; 64 tests green, DIAG 266/266, pushed ec92d8d
- 2026-12-08: M3 Expect: 100-continue — expectContinue/hundredContinueBytes; 63 tests green, DIAG 266/266, pushed dbed264
- 2026-12-08: M3 upgrade handoff — upgraded/upgradeRemaining(); 61 tests green, DIAG 266/266, pushed acccc20
- 2026-12-08: M3 keep-alive/close — Message.shouldKeepAlive/closeRequested; 60 tests green, DIAG 266/266, pushed 0a4187d
- 2026-12-08: M3 pipelined requests in one input stream — MessageParser.nextMessage() drains completed messages across reset; 57 tests green, DIAG 266/266, pushed ee31031
- 2026-12-07: M2 closed — pauseCallback internal; spans carry bytes (decision 0004); high-level MessageParser (decision 0005)
- 2026-12-04: repository set up with README, AGENTS, ROADMAP and STATUS.