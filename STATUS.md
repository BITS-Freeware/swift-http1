# Status

- **Current milestone:** M5 (Safety: limits + fuzz + smuggling + docs/SECURITY.md) — in progress.
- **Last done:** M5 groundwork — Limits struct, ParserOptions.strict/unlimited, LimitChecker wired into MessageParser; 91 tests green, DIAG 266/266.
- **Next step:** Final check.sh + fuzz in quick mode; commit & push M5.
- **Blocked on:** nothing.

## Needs the Maintainer

- Nothing yet.

## Log
- 2026-12-08: M5 — Limits struct + ParserOptions.strict + LimitChecker wired into MessageParser; 12 smuggling tests + 5k fuzz test added; 91 tests green, DIAG 266/266
- 2026-12-08: M4 — Serializer + body-span accumulation fix; 78 tests green, DIAG 266/266, pushed 3672d38
- 2026-12-08: M3 pipelined split-at-every-byte test; spans accumulate across chunk accepts; 64 tests green, DIAG 266/266, pushed ec92d8d
- 2026-12-08: M3 Expect: 100-continue — expectContinue/hundredContinueBytes; 63 tests green, DIAG 266/266, pushed dbed264
- 2026-12-08: M3 upgrade handoff — upgraded/upgradeRemaining(); 61 tests green, DIAG 266/266, pushed acccc20
- 2026-12-08: M3 keep-alive/close — Message.shouldKeepAlive/closeRequested; 60 tests green, DIAG 266/266, pushed 0a4187d
- 2026-12-08: M3 pipelined requests in one input stream — MessageParser.nextMessage() drains completed messages across reset; 57 tests green, DIAG 266/266, pushed ee31031
- 2026-12-07: M2 closed — pauseCallback internal; spans carry bytes (decision 0004); high-level MessageParser (decision 0005)
- 2026-12-04: repository set up with README, AGENTS, ROADMAP and STATUS.
