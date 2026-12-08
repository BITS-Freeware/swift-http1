# 0005 — High-level MessageParser

## Context

M2 requires a high-level API on top of the fine-grained parser: request/response
head (method or status, target, version, headers), body data as bytes, trailers
as Fields, and end of message. Decision 0001 already fixed that this is a
convenience layer, not a replacement for the event model.

## Decision

- Add `MessageParser` in `Sources/HTTP1/MessageParser.swift`: a thin wrapper over
  the fine-grained `Parser`. It accumulates events and exposes a `Message` value
  with `kind`, `method`/`target`/`status`/`reason`, `versionMajor`/`versionMinor`,
  `headers` (an ordered `Fields`), `body` (bytes), `trailers` (a `Fields` if the
  message ended with a zero-length chunk), `finished`, and `finishState`.
- Trailers: llhttp has no trailer-specific events — after a zero-length chunk it
  emits regular `header_field`/`header_value` spans and `header_field complete` /
  `header_value complete` events. `MessageParser` switches from `headers` to
  `trailerFields` when it sees a 0-length chunk header, and from then on treats
  header events as trailer fields. Chunk data is still captured throughout,
  after the final chunk or earlier, so zero-length chunks contribute nothing.
- Requests with a body (e.g. `Transfer-Encoding: chunked` POST) are handled
  the same as responses; `kind` distinguishes them.

## Consequences

- The high-level API is public and tested; the fine-grained event model is
  unchanged (still the only 1:1 oracle).
- Trailer detection relies on the llhttp 0-length chunk event, which is a
  stable contract.
