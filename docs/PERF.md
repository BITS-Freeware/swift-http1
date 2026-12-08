# Performance

Benchmark (`benchmarks/main.swift`, target `bench`):

- Parse 1,000,000 typical HTTP/1.1 requests (GET request line + 4 headers).
- Serialize 1,000,000 typical requests (the same path).
- Parse 100,000 chunked responses (HTTP/1.1 200 OK + 60 chunks).

Run with: `HTTP1_BENCH_ITER=1000000 swift run --package-path . bench`
(quick mode: `scripts/check.sh` uses `HTTP1_BENCH_ITER=10000`).

Measured on this machine, arm64 macOS, Debug build, 2026-12-08:

| Metric | Iterations | Elapsed | Throughput |
| --- | ---: | ---: | ---: |
| request-parse | 1,000,000 | 35.34 s | **28,294 req/s** |
| request-serialize | 1,000,000 | 4.91 s | **203,688 req/s** |
| chunked-parse | 100,000 | 43.38 s | **2,306 resp/s** |

(The `chunked-parse` figure uses `HTTP1_BENCH_ITER/10` iterations, so the
headline is 100,000 responses over 43.38 s = 2,306 resp/s.)

Notes: Debug build; this is a baseline, not a target. A release build is
expected to be materially faster. The parser is dominated by the llhttp
state machine and per-event allocation; the serializer is simpler and
scales much faster.
