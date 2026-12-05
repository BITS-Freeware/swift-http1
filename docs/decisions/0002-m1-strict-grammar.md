# 0002 — M1 strict-mode grammar decisions

## Context

M1 builds the start-line and header-field parsers. RFC 9112/9110 leave a few
choices open (obs-fold handling, whitespace-as-SP in the start line, which
HTTP versions to accept). The library's default is strict: reject everything
RFC 9112 says a recipient must reject or may reject for safety.

## Decision

- **Start-line separators are single SP only.** `request-line` and
  `status-line` use `SP` between components. A leading, trailing, or doubled
  SP (or HTAB) is rejected as `badSeparator`. RFC 9112 §3/§4 note that
  lenient whitespace parsing is a request-smuggling and header-splitting risk,
  so strict mode does not accept it.
- **HTTP-version is case-sensitive and single-digit.** `HTTP-name = %s"HTTP"`
  (case-sensitive), `HTTP-version = HTTP-name "/" DIGIT "." DIGIT`. Any
  single-digit major/minor is accepted (e.g. `HTTP/1.0` and `HTTP/1.1`);
  `http/1.1`, `HTTP/1.10`, `HTTP/1` are rejected.
- **Status-code is exactly 3 digits.** A 4th digit is `badStatus`; a missing
  or non-SP byte after the code is `badSeparator` (the separating SP is
  mandatory even when the reason-phrase is absent, RFC 9112 §4).
- **reason-phrase is optional** and, when present, is
  `1*( HTAB / SP / VCHAR / obs-text )`.
- **No whitespace between field-name and colon.** RFC 9112 §5.1: a server
  MUST reject with 400. Strict mode rejects as `whitespaceBeforeColon`.
- **obs-fold is rejected** as `obsFold`. RFC 9110 §5.2 deprecates obs-fold and
  says a server MUST reject it or replace the fold with a single SP; strict
  mode rejects.
- **field-name is a token** (RFC 9110 §5.1); field-value bytes follow
  RFC 9110 §5.5 (VCHAR / obs-text / SP / HTAB).
- **request-target forms** are validated per RFC 9112 §3.2.1–3.2.4:
  origin-form for any method, absolute-form for any method, authority-form
  only for CONNECT, asterisk-form only for OPTIONS. `uri-host` includes
  IPv4address (RFC 3986 §3.2.2), so `CONNECT 1.2.3.4:80` is valid and
  `CONNECT 999.1.2.3:80` (out-of-range octet) is rejected.

## Consequences

- Strict mode is the default and is the only mode implemented in M1; the
  lenient flags in `ParserOptions` are wired up in later milestones.
- A target containing a SP breaks the request-line split (4 parts), so the
  error is `badSeparator`, not `badTarget`; a HTAB in the target does not
  break the SP-only split but fails pchar validation as `badTarget`.
