#!/usr/bin/env python3
"""Convert llhttp's markdown test cases into JSON for swift-http1's conformance harness.

Reads the llhttp checkout (test/request/*.md and test/response/*.md) and writes one
JSON file per case under Tests/Conformance/llhttp/. The input bytes are decoded with
the exact pipeline llhttp's own test runner (test/md-test.ts) applies, so the JSON
input is byte-for-byte what llhttp feeds its parser.

Usage:
    scripts/convert-llhttp.py <llhttp-checkout-dir> <out-dir>

The out-dir must contain a SOURCE.md naming the upstream commit and license.
This script is kept so the conversion can be redone when llhttp updates.
"""
import base64
import json
import os
import re
import sys


def decode_input(raw: str) -> bytes:
    """Reproduce llhttp's input decoding (test/md-test.ts runTest)."""
    s = raw
    # Remove trailing newline (JS: input.replace(/\n$/, ''))
    s = s[:-1] if s.endswith("\n") else s
    # Remove escaped newlines: a backslash directly before a newline drops the newline
    s = re.sub(r"\\(\r\n|\r|\n)", "", s)
    # Normalize all newlines to CRLF
    s = re.sub(r"\r\n|\r|\n", "\r\n", s)
    # Replace escaped CRLF, tabs, form-feed
    s = s.replace("\\r", "\r")
    s = s.replace("\\n", "\n")
    s = s.replace("\\t", "\t")
    s = s.replace("\\f", "\f")
    # Hex escapes
    s = re.sub(r"\\x([0-9a-fA-F]+)", lambda m: chr(int(m.group(1), 16)), s)
    # Octal escapes
    s = re.sub(r"\\([0-7]{1,3})", lambda m: chr(int(m.group(1), 8)), s)
    # llhttp's runner feeds Buffer.from(input), which is UTF-8
    return s.encode("utf-8")


def decode_expected(raw: str):
    """Reproduce llhttp's expected-log decoding. Returns a list of {kind,value}."""
    s = raw
    s = s.replace("\\t", "\t")
    s = s.replace("\\f", "\f")
    lines = s.split("\n")[:-1]  # drop trailing empty
    out = []
    for line in lines:
        if line.startswith("/"):
            out.append({"kind": "regex", "value": line.strip()[1:-1]})
        else:
            out.append({"kind": "text", "value": line})
    return out


def parse_meta(text: str):
    """Parse the <!-- meta={...} --> comment into a dict."""
    m = re.search(r"<!--\s*meta=(\{.*?\})\s*-->", text, re.S)
    if not m:
        return {}
    blob = m.group(1)
    # The meta is JSON-ish but may have unquoted keys/values in some files; normalize.
    try:
        return json.loads(blob)
    except json.JSONDecodeError:
        # Fallback: quote bare keys and values
        fixed = re.sub(r"([\"']?)([A-Za-z_][A-Za-z0-9_-]*)\1\s*:", r'"\2":', blob)
        fixed = re.sub(r":\s*([A-Za-z_][A-Za-z0-9_-]*)(\s*[,}])", r': "\1"\2', fixed)
        try:
            return json.loads(fixed)
        except json.JSONDecodeError:
            return {"type": re.search(r'"type"\s*:\s*"([^"]+)"', blob).group(1)}


def lenient_options(meta_type: str):
    """Map an llhttp meta type to the list of lenient option names it enables."""
    base = meta_type
    if base.startswith("request-") or base.startswith("response-"):
        base = base.split("-", 1)[1]
    mapping = {
        "lenient-headers": ["lenientHeaders"],
        "lenient-header-value-relaxed": ["lenientHeaderValueRelaxed"],
        "lenient-version": ["lenientVersion"],
        "lenient-keep-alive": ["lenientKeepAlive"],
        "lenient-chunked-length": ["lenientChunkedLength"],
        "lenient-transfer-encoding": ["lenientTransferEncoding"],
        "lenient-optional-cr-before-lf": ["lenientOptionalCrBeforeLf"],
        "lenient-optional-lf-after-cr": ["lenientOptionalLfAfterCr"],
        "lenient-optional-crlf-after-chunk": ["lenientOptionalCrlfAfterChunk"],
        "lenient-spaces-after-chunk-size": ["lenientSpacesAfterChunkSize"],
        "lenient-data-after-close": ["lenientDataAfterClose"],
        "lenient-all": [
            "lenientHeaders",
            "lenientHeaderValueRelaxed",
            "lenientVersion",
            "lenientKeepAlive",
            "lenientChunkedLength",
            "lenientTransferEncoding",
            "lenientOptionalCrBeforeLf",
            "lenientOptionalLfAfterCr",
            "lenientOptionalCrlfAfterChunk",
            "lenientSpacesAfterChunkSize",
            "lenientDataAfterClose",
        ],
    }
    return mapping.get(base, [])


def parse_file(path: str):
    """Yield (name, meta, http_raw, log_raw) for each test in a markdown file."""
    text = open(path, encoding="utf-8").read()
    lines = text.split("\n")
    heads = [(i, l) for i, l in enumerate(lines) if re.match(r"^#{1,6} ", l)]
    for idx, (i, l) in enumerate(heads):
        end = heads[idx + 1][0] if idx + 1 < len(heads) else len(lines)
        block = "\n".join(lines[i + 1 : end])
        nhttp = len(re.findall(r"^```http\s*$", block, flags=re.M))
        nlog = len(re.findall(r"^```log\s*$", block, flags=re.M))
        if nhttp != 1 or nlog != 1:
            continue  # a group heading, not a test
        name = re.sub(r"^#+\s*", "", l).strip()
        meta = parse_meta(block)
        # The fence's own newline is not part of the code block's text.
        http_raw = re.search(r"^```http[ \t]*\n(.*?)^```\s*$", block, re.S | re.M).group(1)
        log_raw = re.search(r"^```log[ \t]*\n(.*?)^```\s*$", block, re.S | re.M).group(1)
        yield name, meta, http_raw, log_raw


def slug(name: str, idx: int) -> str:
    s = re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-")
    return f"{idx:03d}-{s[:60]}" if s else f"{idx:03d}"


def main():
    if len(sys.argv) != 3:
        print(__doc__)
        sys.exit(1)
    src, out = sys.argv[1], sys.argv[2]
    os.makedirs(out, exist_ok=True)
    files = sorted(
        [os.path.join(src, "test", "request", f) for f in os.listdir(os.path.join(src, "test", "request")) if f.endswith(".md")]
        + [os.path.join(src, "test", "response", f) for f in os.listdir(os.path.join(src, "test", "response")) if f.endswith(".md")]
    )
    cases = []
    for path in files:
        rel = os.path.relpath(path, src)
        for name, meta, http_raw, log_raw in parse_file(path):
            mtype = meta.get("type", "")
            if mtype.startswith("request"):
                kind = "request"
            elif mtype.startswith("response"):
                kind = "response"
            else:
                continue
            finish = mtype.endswith("-finish")
            data = decode_input(http_raw)
            cases.append(
                {
                    "file": rel,
                    "name": name,
                    "kind": kind,
                    "finish": finish,
                    "lenient": lenient_options(mtype),
                    "noScan": meta.get("noScan", False) is True,
                    "pause": meta.get("pause"),
                    "skipBody": meta.get("skipBody", False) is True,
                    "input": base64.b64encode(data).decode("ascii"),
                    "expected": decode_expected(log_raw),
                }
            )
    # Assign stable ids: file-order then heading-order
    for i, c in enumerate(cases):
        c["id"] = slug(c["name"], i)
    # Write one JSON per case
    for c in cases:
        with open(os.path.join(out, c["id"] + ".json"), "w", encoding="utf-8") as f:
            json.dump(c, f, indent=2, ensure_ascii=False)
            f.write("\n")
    # Write an index
    with open(os.path.join(out, "index.json"), "w", encoding="utf-8") as f:
        json.dump([c["id"] for c in cases], f, indent=2)
        f.write("\n")
    print(f"converted {len(cases)} cases from {len(files)} files")


if __name__ == "__main__":
    main()
