# 0007 — Align RequestTarget.validate with the strict parser

## Context

The serializer validates the request-target with `RequestTarget.validate`, which
implements the RFC 9112 §3.2 grammar strictly (pchar-based origin-form,
absolute-URI, authority-form CONNECT-only, asterisk-form OPTIONS-only). The
strict parser (the LLMachine state machine) is more permissive: in the
request-target position it accepts any printable byte 0x21–0x7E (rejecting
HTAB 0x09, DEL 0x7F, and high bytes 0x80+), accepts `*` for any method, and
accepts authority-form only for CONNECT.

This mismatch caused 6 llhttp conformance cases to fail the round-trip test:
the parser accepted the target, but the serializer refused it as `badTarget`:

- 087 `M-SEARCH *` (asterisk-form for a non-OPTIONS method)
- 155/156 `POST /post_identity_body_world?q=search#hey` (`#` in query)
- 167 `GET /with_"lovely"_quotes?foo=\"bar\"` (`"` in path/query)
- 171 `GET /test.cgi?query=|` (`|` in query)
- 174 `GET /forums/1/topics/2375?page=1#posts-17408` (`#` in query)

The conformance target is llhttp's test suite, so the serializer must accept
exactly what the strict parser accepts.

## Decision

`RequestTarget.validate` now mirrors the LLMachine's URL state machine
exactly, including its **method-dependent entry point**. `invokeIsEqualMethod`
routes CONNECT to `urlEntryConnect` → `urlServer` (the authority state
machine) and every other method to `urlEntryNormal` → `urlStart`:

- **CONNECT**: the whole target is validated as a server (`urlServer`). The
  server byte set accepts `*`, `/`, `:`, `@`, `?` and the host characters, so
  `example.com`, `a:b`, `a/b`, `a?b`, `a@b`, `*`, `/a`, and even
  `http://example.com` are all valid. Bytes outside the server set (`"`, `|`,
  `#`, HTAB, DEL, high bytes) are rejected.
- **other methods**: `urlStart` routes `*` → asterisk-form (accepted for any
  method, not just OPTIONS), `/` → origin-form, and an alpha first byte →
  `urlSchema` (absolute-form, which requires `://`). An alpha-first target
  without `://` (authority-form) is rejected for non-CONNECT methods.
- Within origin/absolute-form, the path, query and fragment states each accept
  their own byte set (0x21–0x7E for path; 0x20–0x7E for query and fragment),
  so non-pchar bytes like `"`, `|`, `#` and incomplete pct-encodings are
  accepted, matching the parser.

The RFC-strict pchar grammar is no longer the gate; the parser's per-state
byte sets are. The parser is the conformance oracle.

## Consequences

- The serializer and the strict parser now agree on every target, so the
  round-trip test passes for all 17 cases.
- The target is not a request-smuggling vector (body framing is), so relaxing
  it does not weaken smuggling protection.
- The RFC-strict grammar is still available in `Grammar.swift` for other uses.
- `StartLineTests` assertions that expected `badTarget` for `"`, `|`, `#`, and
  `*` for non-OPTIONS are updated to expect success (matching the parser).
