# swift-http1

HTTP/1.1 messages for Swift: an incremental, allocation-light parser and serializer for requests and responses exactly as RFC 9110 and RFC 9112 define them, with chunked transfer coding, trailers, and strict defaults that block request smuggling. No dependencies. Works on macOS, iOS and Linux.

Status: early development. See `ROADMAP.md` and `STATUS.md`. License: MIT. The state machine is generated from [llhttp](https://github.com/nodejs/llhttp) (MIT); see `THIRD_PARTY_NOTICES.md`.
