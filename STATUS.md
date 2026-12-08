# Status

- **Current milestone:** M7 (Docs + v0.1.0) — README + CHANGELOG + tag v0.1.0.
- **Last done:** M6 — benchmark executable + docs/PERF.md; 91 tests green, DIAG 266/266, pushed. M7 started — README rewritten with test-verified API examples, CHANGELOG.md added, version bumped to 0.1.0.
- **Next step:** tag v0.1.0 and push, then list "Move to BITS-Freeware" under Needs the Maintainer.
- **Blocked on:** nothing.

## Needs the Maintainer

- Nothing yet.

## Log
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