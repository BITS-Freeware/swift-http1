# Status

- **Current milestone:** M8 (close the gaps, 0.1.1). All five bullets are done; the only remaining "Done when" item is pushing tag `v0.1.1` on a commit whose CI is green on both platforms.
- **Last done:** M8 bullet 5 — `docs/SECURITY.md` lists each smuggling pattern with its test name; `SmugglingTests` covers `Content-Length` values with a sign/inner space/list and `Transfer-Encoding` values with an unknown token, `chunked` not last, a space/tab before the colon, and duplicated headers (valid forms accepted). 129 tests green, DIAG 266/266. Version bumped to 0.1.1, CHANGELOG 0.1.1 entry added.
- **Next step:** wait for CI green on `912468f` (Bump version to 0.1.1), then push tag `v0.1.1` on that commit, then list "Move to BITS-Freeware" under Needs the Maintainer.
- **Blocked on:** CI on `912468f` (running).

## Needs the Maintainer

- Nothing until M8 is done (the move to BITS-Freeware waits for v0.1.1).

## Log
- 2026-12-10: M8 bullet 5 — SECURITY.md lists each smuggling pattern with its test name; SmugglingTests covers CL sign/inner-space/list and TE unknown-token/chunked-not-last/space-or-tab-before-colon/duplicated; 129 tests green, DIAG 266/266, pushed a0e1b70.
- 2026-12-10: M8 bullet 4 — PipelinedSplitTests pipelines of three (CL + chunked, requests + responses) split at every byte and every pair of positions; 116 tests green, DIAG 266/266, pushed b6dc488.
- 2026-12-10: M8 bullet 2 — testSeededRandomRoundTrip generates chunked/CL bodies, trailers, 1.0/1.1, 1xx/204/304, empty/space values, repeated names; compares whole message; 112 green, pushed e04b850.
- 2026-12-10: M8 bullet 1 — `testValidCasesRoundTrip` compares whole messages via `nextMessage()`; all 17 serializer refusals fixed (framing rules mirror the LLMachine); 112 tests green, DIAG 266/266, pushed 8170240.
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