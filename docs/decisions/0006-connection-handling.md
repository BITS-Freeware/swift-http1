# 0006: Connection handling for M3

## Context

M3 asks for keep-alive and `Connection: close` (both versions), pipelined
requests in one input stream, `Expect: 100-continue`, and the upgrade handoff.
llhttp already handles keep-alive/close and emits a `.pause`/`error 22` at
end-of-headers for upgrades, and already resets between pipelined messages.

## Decision

1. **Pipelined requests**: use the existing low-level `Parser` (it emits
   `messageComplete` then `reset` and starts the next `messageBegin` in the same
   `accept()` call). No new machinery.
2. **Keep-alive / Connection: close**: high-level `ConnectionHandler` class
   wraps `MessageParser` and tracks per-connection state. It exposes
   `shouldKeepAlive: Bool` after each message completes and
   `closeRequested: Bool` (from `Connection: close`), derived from the
   `messageComplete` event plus the headers' `connection`/`transfer-encoding`
   fields.
3. **Upgrade handoff**: `MessageParser`/`Parser` surface the upgrade pause as
   an explicit event (`.pause`) and stop; the caller takes the unconsumed
   bytes (`Parser.remaining`) as upgrade protocol input. `Connection:
   Upgrade` requests / `101` responses are detected the same way as llhttp
   does: the headers-complete flags carry upgrade (bit 16) and the pause
   callback emits error 22.
4. **Expect: 100-continue**: llhttp does not implement it. The library raises
   an event `.expectContinue` (new Event case) when a request headers-complete
   arrives with `Expect: 100-continue`; the caller answers with `100 Continue`
   and continues parsing the body via `Parser.resume`.

## Consequences

- New `Response`/`Request`-facing API surface; low-level `Parser` unchanged.
- New `Event.expectContinue` case; `MessageParser` exposes `expectContinue`.
- `ConnectionHandler` added under `Sources/HTTP1/`.
