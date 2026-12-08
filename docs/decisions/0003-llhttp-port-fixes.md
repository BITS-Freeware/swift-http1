# 0003 — Matching llhttp exactly: transpiler, fixture and harness fixes

## Context

M2 needs every llhttp case to pass. With the transpiled state machine wired in,
69 of 266 cases passed. Reading the failures against llhttp's generated C
(`src/llhttp.c` on llhttp's `release` branch, SHA-256
`a40d8546ea80981acab811bade686fbeaf2d595ffce158de81f965ddd189f36b`), its test
runner (`test/md-test.ts`), and its test callbacks (`test/fixtures/extra.c`)
showed that every failure came from our port or our tooling, not from a rule
llhttp applies and we had missed.

## Decision

`LLMachine.swift` stays generated, never edited by hand. The fixes are made in
the generator and the harness so that regeneration keeps them:

- `execute` keeps stepping while the state changes, even at the end of the
  buffer, because states that consume no input (invokes, span ends, flag
  tests) run there in C too. A state that returns itself with `p` at the end
  stops the loop.
- `match` is set in byte-switch defaults and lookup-table cases where the C
  sets it. C character literals with escapes (`'\r'`, `'\n'`, `'\t'`, `'\\'`,
  `'\''`, `'"'`, `'\0'`) are decoded; any other multi-character literal stops
  the transpiler. The three switches that lowercase the byte first are
  detected.
- `consume_content_length` moves `p` to the end when the body continues past
  the buffer, as the C does when it returns.
- A callback runs (and logs its event) before a pause is returned, as
  `extra.c` does. Pause modes `on_chunk_extension_name` and
  `on_chunk_extension_value` pause in the `_complete` callbacks.
- Pause states with code 21 log `pause` and resume; the upgrade pause (code 22)
  is reported as an error, as llhttp's runner does.
- Empty spans are logged as `len=0 span[name]=""`.
- An open span stays open across `execute` calls, restarting at the next
  chunk's first byte, exactly like llhttp's `_span_pos0`.
- `Parser.accept` executes again after a pause even when no bytes are left,
  and adds the number of bytes fed earlier to every event offset, so offsets
  count from the start of the stream.
- `convert-llhttp.py` decodes inputs as `md-test.ts` does: the newline after
  the opening fence is not part of the block, and one trailing newline is
  removed. The fixtures were regenerated from the commit in `SOURCE.md`; the
  case ids did not change.

`ChunkSplitTests` checks the chunk-split property on every case llhttp scans
(`noScan` false), at every split point and one byte at a time, after joining
adjacent pieces of the same span.

## Consequences

- All 266 cases pass and `expected-failures.txt` is empty.
- Event offsets are now stream offsets. A caller that fed several chunks and
  read per-chunk offsets would see larger numbers; nothing outside the tests
  used them.
- `Event.span` still holds a `String`, which loses bytes that are not UTF-8.
  ROADMAP M2 lists the change to bytes as the next step.
- `THIRD_PARTY_NOTICES.md` carries llhttp's MIT license, since the generated
  state machine and the fixtures derive from it.
