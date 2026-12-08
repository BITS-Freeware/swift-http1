#!/usr/bin/env python3
"""Transpile llhttp's generated C state machine into Swift.

Reads the generated `build/c/llhttp.c` (produced by llhttp's own
`bin/generate.ts` from the llparse DSL) and emits a Swift file that
reproduces the state machine exactly: the same states, the same byte
matches, the same lookup tables, the same match-sequence blobs, the same
callback invocations, and the same error/pause routing.

Faithfulness note: the C `llhttp__internal__run` is one function with a
`switch` over the current state and `goto` to jump between states; the
`match` local persists across those gotos. The Swift port keeps the same
states and the same per-state bodies, but expresses each `goto` as a
`return` of the next state and drives them in a loop (the `execute`
wrapper), carrying `match` and the pointer `p` across iterations. This
reproduces the C's pointer advances exactly, so every callback fires at
the same offset.

Usage:
    python3 scripts/transpile-llhttp.py <path-to-llhttp.c> <out.swift>
"""
import re
import sys


def read(path):
    with open(path, "r") as f:
        return f.read()


def strip_comments(text):
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    text = re.sub(r"//[^\n]*", "", text)
    return text


def extract_function(text, sig_start):
    i = text.index("{", text.index(sig_start))
    depth = 0
    j = i
    while j < len(text):
        if text[j] == "{":
            depth += 1
        elif text[j] == "}":
            depth -= 1
            if depth == 0:
                return text[i + 1:j]
        j += 1
    raise RuntimeError("unbalanced braces for " + sig_start)


STATE_RE = re.compile(r"^\s+(s_n_llhttp__internal__n_[a-z0-9_]+|s_error|s_start): \{", re.M)


def parse_states(text):
    """Parse every state label in llhttp__internal__run.

    The generated C has two regions: the `case` labels inside the main
    `switch (state->_current)` (4-space indent) and the bare labels after the
    switch (2-space indent) that are reached only via `goto`. Both are live
    states, so search the whole function body, not just the switch body.
    """
    run_body = extract_function(text, "static llparse_state_t llhttp__internal__run(")

    ms = list(STATE_RE.finditer(run_body))
    states = {}
    for k, m in enumerate(ms):
        name = m.group(1)
        start = m.end()
        end = ms[k + 1].start() if k + 1 < len(ms) else len(run_body)
        states[name] = run_body[start:end]
    return states


def parse_blobs(text):
    blobs = {}
    for m in re.finditer(r"static const unsigned char (llparse_blob\d+)\[\]\s*=\s*\{([^}]*)\}", text):
        name = m.group(1)
        raw = m.group(2)
        vals = []
        for tok in re.findall(r"0x[0-9a-fA-F]+|'[^']*'", raw):
            if tok.startswith("0x"):
                vals.append(int(tok, 16))
            else:
                c = tok[1:-1]
                if c == "\\r":
                    vals.append(0x0d)
                elif c == "\\n":
                    vals.append(0x0a)
                elif c == "\\t":
                    vals.append(0x09)
                else:
                    vals.append(ord(c[0]))
        blobs[name] = vals
    return blobs


def parse_lookup_tables(states):
    tables = {}
    for name, body in states.items():
        m = re.search(r"static uint8_t lookup_table\[\]\s*=\s*\{([^}]*)\};", body)
        if not m:
            continue
        vals = [int(x, 0) for x in re.findall(r"0x[0-9a-fA-F]+|\d+", m.group(1))]
        cases = []
        for cm in re.finditer(r"case\s+(\d+):\s*\{([^}]*)\}", body):
            inner = cm.group(2)
            gm = GOTO_RE.search(inner)
            mm = re.search(r"match\s*=\s*(-?\d+);", inner)
            cases.append((int(cm.group(1)), gm.group(1) if gm else None, _case_inc(inner), int(mm.group(1)) if mm else None))
        dm = re.search(r"default:\s*\{([^}]*)\}", body)
        if dm:
            gm = GOTO_RE.search(dm.group(1))
            mm = re.search(r"match\s*=\s*(-?\d+);", dm.group(1))
            cases.append((-1, gm.group(1) if gm else None, _case_inc(dm.group(1)), int(mm.group(1)) if mm else None))
        tables[name] = (vals, cases)
    return tables


def swift_state_name(c_name):
    base = c_name
    for prefix in ("s_n_llhttp__internal__n_", "s_n_"):
        if base.startswith(prefix):
            base = base[len(prefix):]
            break
    if base == "error":
        return "error"
    if base == "start":
        return "start"
    parts = base.split("_")
    out = parts[0]
    for p in parts[1:]:
        if p:
            out += p[0].upper() + p[1:]
    return out


GOTO_RE = re.compile(r"goto\s+(s_n_llhttp__internal__n_[a-z0-9_]+|s_error|s_start);")


def _case_inc(inner):
    # llhttp's generated C advances the pointer with `p++;` (not `p += 1;`).
    # Match both forms so no byte/lookup state silently drops its advance.
    return re.search(r"\bp\s*(\+\+|\+\s*1)\s*;", inner) is not None


def parse_byte_match(body):
    """Parse a `switch (*p)` state. Cases may be char literals ('r') or numeric
    (10). Each case records whether it does `p++` before its goto."""
    cases = []
    for m in re.finditer(r"case\s+'([^']+)':\s*\{([^}]*)\}", body):
        ch = m.group(1)
        inner = m.group(2)
        gm = GOTO_RE.search(inner)
        next_state = gm.group(1) if gm else None
        mm = re.search(r"match\s*=\s*(-?\d+);", inner)
        match = int(mm.group(1)) if mm else None
        # C escape sequences arrive as two characters (backslash and a letter). A bare letter is the letter
        # itself: an earlier version mapped 'r', 'n' and 't' to CR, LF and TAB, so those letters never matched.
        escapes = {"\\r": "\r", "\\n": "\n", "\\t": "\t", "\\\\": "\\", "\\'": "'", '\\"': '"', "\\0": "\0"}
        if ch in escapes:
            ch = escapes[ch]
        elif len(ch) != 1:
            raise SystemExit("unsupported char literal %r" % ch)
        cases.append((ch, next_state, match, _case_inc(inner)))
    for m in re.finditer(r"case\s+(\d+):\s*\{([^}]*)\}", body):
        val = int(m.group(1))
        inner = m.group(2)
        gm = GOTO_RE.search(inner)
        next_state = gm.group(1) if gm else None
        mm = re.search(r"match\s*=\s*(-?\d+);", inner)
        match = int(mm.group(1)) if mm else None
        cases.append((val, next_state, match, _case_inc(inner)))
    dm = re.search(r"default:\s*\{([^}]*)\}", body)
    default = None
    default_inc = False
    default_match = None
    if dm:
        gm = GOTO_RE.search(dm.group(1))
        default = gm.group(1) if gm else None
        default_inc = _case_inc(dm.group(1))
        mm = re.search(r"match\s*=\s*(-?\d+);", dm.group(1))
        default_match = int(mm.group(1)) if mm else None
    # llparse lowercases ASCII letters before some switches: `switch (((*p) >= 'A' && (*p) <= 'Z' ? (*p | 0x20) : (*p)))`.
    lower = re.search(r"switch\s*\(\(\(\*p\)\s*>=\s*'A'\s*&&\s*\(\*p\)\s*<=\s*'Z'\s*\?\s*\(\*p\s*\|\s*0x20\)\s*:\s*\(\*p\)\)\)", body) is not None
    return cases, default, default_inc, default_match, lower


def parse_match_seq(body):
    vm = re.search(r"llparse__match_sequence_(id|to_lower|to_lower_unsafe)\(state, p, endp, (llparse_blob\d+), (\d+)\)", body)
    if not vm:
        return None
    variant = vm.group(1)
    blob = vm.group(2)
    blen = int(vm.group(3))
    cm = re.search(r"case kMatchComplete:\s*\{([^}]*)\}", body)
    next_state = None
    match = None
    if cm:
        gm = GOTO_RE.search(cm.group(1))
        next_state = gm.group(1) if gm else None
        mm = re.search(r"match\s*=\s*(-?\d+);", cm.group(1))
        match = int(mm.group(1)) if mm else None
    em = re.search(r"case kMatchMismatch:\s*\{[^}]*?goto\s+(s_n_llhttp__internal__n_[a-z0-9_]+|s_error|s_start);", body)
    error = em.group(1) if em else None
    return (variant, blob, blen, next_state, match, error)


def parse_invoke(body):
    im = re.search(r"switch\s*\(\s*(llhttp__[a-z_0-9]+)\(state, p, endp(?:,\s*match)?\)\s*\)", body)
    if not im:
        return None
    fn = im.group(1)
    cases = []
    for cm in re.finditer(r"case\s+(\d+):\s*goto\s+(s_n_llhttp__internal__n_[a-z0-9_]+|s_error|s_start);", body, re.S):
        cases.append((int(cm.group(1)), cm.group(2)))
    dm = re.search(r"default:\s*goto\s+(s_n_llhttp__internal__n_[a-z0-9_]+|s_error|s_start);", body, re.S)
    default = dm.group(1) if dm else None
    return (fn, cases, default)


def parse_lenient_flags(text):
    """Map each `test_lenient_flags[_N]` helper to the bit it tests.

    The generated C has one helper per lenient flag, each of the form
    `return (state->lenient_flags & <bit>) == <bit>;`. The base name
    (no suffix) and every `_N` variant must be routed to a helper that
    tests the right bit, so parse the bit out of each definition.
    """
    bits = {}
    for m in re.finditer(
        r"int (llhttp__internal__c_test_lenient_flags(?:_\d+)?)\s*\([^;]*?\)\s*\{\s*return\s*\(state->lenient_flags\s*&\s*(\d+)\)\s*==\s*\d+;",
        text):
        bits[m.group(1)] = int(m.group(2))
    return bits


def parse_span_start(body):
    m = re.search(r"state->_span_pos0\s*=\s*\(void\*\)\s*p;\s*state->_span_cb0\s*=\s*(llhttp__[a-z_0-9]+);", body)
    if not m:
        return None
    cb = m.group(1)
    gm = GOTO_RE.search(body)
    next_state = gm.group(1) if gm else None
    return (cb, next_state)


def parse_span_end(body):
    m = re.search(r"err\s*=\s*(llhttp__[a-z_0-9]+)\(state, start, p\);", body)
    if not m:
        return None
    cb = m.group(1)
    gm = GOTO_RE.search(body)
    next_state = gm.group(1) if gm else None
    # span_end states consume one byte before the goto (e.g. the colon in
    # span_end_llhttp__on_header_field_1). Record the increment so the
    # generated state advances p.
    inc = re.search(r"\bp\s*(\+\+|\+\s*1)\s*;", body) is not None
    return (cb, next_state, inc)


def parse_error(body):
    em = re.search(r"state->error\s*=\s*(0x[0-9a-fA-F]+|\d+);", body)
    rm = re.search(r'state->reason\s*=\s*"([^"]*)";', body)
    if not em:
        return None
    code = int(em.group(1), 0)
    reason = rm.group(1) if rm else ""
    return (code, reason)


def parse_pause(body):
    em = re.search(r"state->error\s*=\s*(0x[0-9a-fA-F]+|\d+);", body)
    rm = re.search(r'state->reason\s*=\s*"([^"]*)";', body)
    cm = re.search(r"state->_current\s*=\s*\(void\*\)\s*\(intptr_t\)\s*(s_n_llhttp__internal__n_[a-z0-9_]+|s_error|s_start)", body)
    if not em:
        return None
    code = int(em.group(1), 0)
    reason = rm.group(1) if rm else ""
    resume = cm.group(1) if cm else None
    # A pause state resumes at a real state; a callback-error state sets
    # _current to s_error. Only treat it as a pause when it resumes somewhere
    # real, otherwise it is a plain error state.
    if resume is None or resume == "s_error":
        return None
    return (code, reason, resume)


def parse_consume_content_length(body):
    """`consume_content_length[_1]`: skip `content_length` body bytes, then
    jump to the body span-end state. Returns (next_state) or None."""
    if "content_length" not in body or "avail" not in body:
        return None
    gm = GOTO_RE.search(body)
    next_state = gm.group(1) if gm else None
    if not next_state:
        return None
    return (next_state,)


def parse_eof(body):
    """`n_eof`: skip every remaining byte, staying in `n_eof`."""
    gm = GOTO_RE.search(body)
    next_state = gm.group(1) if gm else None
    if not next_state:
        return None
    return (next_state,)


def parse_simple_goto(body):
    """A state that does nothing but `p++` (or not) and `goto` another state.
    Covers the `span_*_stub_*` states. Returns (next_state, has_p_inc) or None."""
    if "goto" not in body:
        return None
    if re.search(r"llhttp__[a-z_0-9]+\s*\(", body):
        return None
    if "lookup_table" in body or "match_sequence" in body:
        return None
    gm = GOTO_RE.search(body)
    next_state = gm.group(1) if gm else None
    if not next_state:
        return None
    return (next_state, _case_inc(body))


def classify(name, body, tables):
    if name in tables:
        return ("lookup", tables[name])
    ms = parse_match_seq(body)
    if ms:
        return ("matchseq", ms)
    inv = parse_invoke(body)
    if inv:
        return ("invoke", inv)
    ss = parse_span_start(body)
    if ss:
        return ("span_start", ss)
    se = parse_span_end(body)
    if se:
        return ("span_end", se)
    pau = parse_pause(body)
    if pau:
        return ("pause", pau)
    err = parse_error(body)
    if err:
        return ("error", err)
    bm = parse_byte_match(body)
    if bm and bm[0]:
        return ("byte", bm)
    if "consume_content_length" in name:
        cc = parse_consume_content_length(body)
        if cc:
            return ("consume_content_length", cc)
    if name.endswith("n_eof"):
        ef = parse_eof(body)
        if ef:
            return ("eof", ef)
    if "stub" in name:
        sg = parse_simple_goto(body)
        if sg:
            return ("simple_goto", sg)
    return ("unknown", body)


def swift_str(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def main():
    if len(sys.argv) != 3:
        print(__doc__)
        sys.exit(1)
    c_path, out_path = sys.argv[1], sys.argv[2]
    text = strip_comments(read(c_path))
    states = parse_states(text)
    blobs = parse_blobs(text)
    tables = parse_lookup_tables(states)
    lenient_bits = parse_lenient_flags(text)

    classified = {}
    unknown = []
    for name, body in states.items():
        kind, info = classify(name, body, tables)
        classified[name] = (kind, info)
        if kind == "unknown":
            unknown.append(name)

    out = []
    out.append("// Generated by scripts/transpile-llhttp.py from llhttp's")
    out.append("// generated C state machine (build/c/llhttp.c). Do not edit.")
    out.append("// llhttp is Copyright (c) 2018 Fedor Indutny, MIT License;")
    out.append("// see THIRD_PARTY_NOTICES.md.")
    out.append("//")
    out.append("// This file reproduces llhttp's state machine: the same states,")
    out.append("// byte matches, lookup tables, match-sequence blobs, callback")
    out.append("// invocations, and error/pause routing. Each C `goto` becomes a")
    out.append("// `return` of the next state; `execute` drives them in a loop,")
    out.append("// carrying the pointer `p` and the `match` local across states,")
    out.append("// so every callback fires at the same offset as in the C.")
    out.append("")
    out.append("import Foundation")
    out.append("")

    out.append("/// The llhttp state machine states, ported 1:1 from the generated C.")
    out.append("enum LLMachineState: Equatable {")
    for name in states:
        out.append("    case " + swift_state_name(name))
    out.append("}")
    out.append("")

    out.append("// Inline lookup tables, ported from the generated C.")
    for name in sorted(tables, key=lambda x: swift_state_name(x)):
        vals, cases = tables[name]
        sn = swift_state_name(name)
        out.append("private let lookup_%s: [UInt8] = [%s]" % (sn, ", ".join(str(v) for v in vals)))
    out.append("")

    out.append("// Match-sequence blobs, ported from the generated C.")
    for name in sorted(blobs, key=lambda x: int(x.replace("llparse_blob", ""))):
        out.append("private let %s: [UInt8] = [%s]" % (name, ", ".join(str(v) for v in blobs[name])))
    out.append("")

    out.append("/// The llhttp state machine, ported from the generated C.")
    out.append("final class LLMachine {")
    out.append("    var index: Int = 0")
    out.append("    var spanPos0: Int? = nil")
    out.append("    var spanCb0: String? = nil")
    out.append("    var error: Int = 0")
    out.append("    var reason: String = \"\"")
    out.append("    var errorPos: Int = 0")
    out.append("    var contentLength: UInt64 = 0")
    out.append("    var type: Int = 0")
    out.append("    var method: Int = 0")
    out.append("    var httpMajor: Int = 0")
    out.append("    var httpMinor: Int = 0")
    out.append("    var headerState: Int = 0")
    out.append("    var lenientFlags: Int = 0")
    out.append("    var upgrade: Int = 0")
    out.append("    var finish: Int = 0")
    out.append("    var flags: Int = 0")
    out.append("    var statusCode: Int = 0")
    out.append("    var initialMessageCompleted: Int = 0")
    out.append("    var current: LLMachineState")
    out.append("    var emit: ((Event) -> Void)? = nil")
    out.append("    var bytes: [UInt8] = []")
    out.append("    var skipBody: Bool = false")
    out.append("    var pauseCallback: String? = nil")
    out.append("")
    out.append("    init(type: Int, lenientFlags: Int) {")
    out.append("        self.type = type")
    out.append("        self.lenientFlags = lenientFlags")
    out.append("        self.current = .start")
    out.append("    }")
    out.append("")
    out.append("    /// Execute the machine over `bytes[start..<end]`. Returns 0 on")
    out.append("    /// success, or a nonzero llhttp error code. Emits events via")
    out.append("    /// `emit` at the exact offsets the C state machine produces.")
    out.append("    func execute(_ start: Int, _ end: Int) -> Int {")
    out.append("        if self.error != 0 { return self.error }")
    out.append("        if self.spanPos0 != nil { self.spanPos0 = start }")
    out.append("        var p = start")
    out.append("        var match = 0")
    out.append("        var state = self.current")
    # Like the C, keep running states after the last byte: states that consume no input (invokes, span ends,
    # flag tests) run even when p == end. Stop only when a consuming state finds no input and returns itself.
    out.append("        while true {")
    out.append("            let next = self.step(state, &p, end, &match)")
    out.append("            if next == .error {")
    out.append("                return self.error")
    out.append("            }")
    out.append("            if next == state && p == end { break }")
    out.append("            state = next")
    out.append("        }")
    out.append("        self.current = state")
    out.append("        if let sp = self.spanPos0 {")
    out.append("            let cb = self.spanCb0 ?? \"\"")
    # Like the C, keep the span open: the next execute restarts it at its
    # first byte, so a span split across chunks is reported in pieces.
    out.append("            let err = self.spanInvoke(cb, start: sp, p: end)")
    out.append("            if err != 0 {")
    out.append("                self.error = err")
    out.append("                self.errorPos = end")
    out.append("                return err")
    out.append("            }")
    out.append("        }")
    out.append("        return 0")
    out.append("    }")
    out.append("")
    out.append("    /// Execute one state. Returns the next state to run, or `.error`.")
    out.append("    /// Advances `p` and updates `match` exactly as the C `goto` flow.")
    out.append("    private func step(_ state: LLMachineState, _ p: inout Int, _ endp: Int, _ match: inout Int) -> LLMachineState {")
    out.append("        switch state {")

    for name in states:
        kind, info = classified[name]
        sn = swift_state_name(name)
        out.append("        case .%s:" % sn)
        if kind == "byte":
            cases, default, default_inc, default_match, lower = info
            out.append("            if p == endp { return .%s }" % sn)
            if lower:
                out.append("            switch (bytes[p] >= 65 && bytes[p] <= 90 ? bytes[p] | 0x20 : bytes[p]) {")
            else:
                out.append("            switch bytes[p] {")
            for ch, next_state, m, inc in cases:
                val = ch if isinstance(ch, int) else ord(ch)
                inc_s = " p += 1;" if inc else ""
                m_s = " match = %d;" % m if m is not None else ""
                out.append("            case %d: %s%s return .%s" % (val, inc_s, m_s, swift_state_name(next_state)))
            if default:
                inc_s = " p += 1;" if default_inc else ""
                m_s = " match = %d;" % default_match if default_match is not None else ""
                out.append("            default: %s%s return .%s" % (inc_s, m_s, swift_state_name(default)))
            out.append("            }")
        elif kind == "lookup":
            vals, cases = info
            out.append("            if p == endp { return .%s }" % sn)
            out.append("            let v = lookup_%s[Int(bytes[p])]" % sn)
            out.append("            switch v {")
            default_entry = None
            for val, next_state, inc, m in cases:
                if val == -1:
                    default_entry = (next_state, inc, m)
                    continue
                inc_s = " p += 1;" if inc else ""
                m_s = " match = %d;" % m if m is not None else ""
                out.append("            case %d: %s%s return .%s" % (val, inc_s, m_s, swift_state_name(next_state)))
            if default_entry is not None:
                inc_s = " p += 1;" if default_entry[1] else ""
                m_s = " match = %d;" % default_entry[2] if default_entry[2] is not None else ""
                out.append("            default: %s%s return .%s" % (inc_s, m_s, swift_state_name(default_entry[0])))
            else:
                out.append("            default: return .error")
            out.append("            }")
        elif kind == "matchseq":
            variant, blob, blen, next_state, m, error = info
            out.append("            if p == endp { return .%s }" % sn)
            out.append("            let mres = self.matchSeq(%s, p: &p, endp: endp, seq: %s, seqLen: %d)" % (swift_str(variant), blob, blen))
            out.append("            switch mres {")
            m_s = " match = %d;" % m if m is not None else ""
            out.append("            case 0: p += 1;%s return .%s" % (m_s, swift_state_name(next_state)))
            out.append("            case 1: return .%s" % sn)
            out.append("            default: return .%s" % swift_state_name(error))
            out.append("            }")
        elif kind == "invoke":
            fn, cases, default = info
            out.append("            let r = self.invoke(%s, p: p, match: match)" % swift_str(fn))
            out.append("            switch r {")
            for val, next_state in cases:
                out.append("            case %d: return .%s" % (val, swift_state_name(next_state)))
            if default:
                out.append("            default: return .%s" % swift_state_name(default))
            out.append("            }")
        elif kind == "span_start":
            cb, next_state = info
            out.append("            if p == endp { return .%s }" % sn)
            out.append("            self.spanPos0 = p")
            out.append("            self.spanCb0 = %s" % swift_str(cb))
            out.append("            return .%s" % swift_state_name(next_state))
        elif kind == "span_end":
            cb, next_state, inc = info
            out.append("            let start = self.spanPos0 ?? p")
            out.append("            self.spanPos0 = nil")
            out.append("            let err = self.spanInvoke(%s, start: start, p: p)" % swift_str(cb))
            out.append("            if err != 0 {")
            out.append("                self.error = err")
            out.append("                self.errorPos = p")
            out.append("                self.current = .%s" % swift_state_name(next_state))
            out.append("                return .error")
            out.append("            }")
            if inc:
                out.append("            p += 1")
            out.append("            return .%s" % swift_state_name(next_state))
        elif kind == "consume_content_length":
            (next_state,) = info
            out.append("            if p == endp { return .%s }" % sn)
            out.append("            let need = self.contentLength")
            out.append("            let avail = UInt64(endp - p)")
            out.append("            if avail >= need {")
            out.append("                p += Int(need)")
            out.append("                self.contentLength = 0")
            out.append("                return .%s" % swift_state_name(next_state))
            out.append("            }")
            out.append("            self.contentLength -= avail")
            # The C `return`s here, ending execute with the whole buffer consumed.
            out.append("            p = endp")
            out.append("            return .%s" % sn)
        elif kind == "eof":
            (next_state,) = info
            out.append("            if p == endp { return .%s }" % sn)
            out.append("            p += 1")
            out.append("            return .%s" % swift_state_name(next_state))
        elif kind == "simple_goto":
            next_state, has_inc = info
            out.append("            if p == endp { return .%s }" % sn)
            if has_inc:
                out.append("            p += 1")
            out.append("            return .%s" % swift_state_name(next_state))
        elif kind == "error":
            code, reason = info
            out.append("            self.error = %d" % code)
            out.append("            self.reason = %s" % swift_str(reason))
            out.append("            self.errorPos = p")
            out.append("            self.current = .error")
            out.append("            emit?(.error(off: p, code: %d, reason: %s))" % (code, swift_str(reason)))
            out.append("            return .error")
        elif kind == "pause":
            code, reason, resume = info
            out.append("            self.error = %d" % code)
            out.append("            self.reason = %s" % swift_str(reason))
            out.append("            self.errorPos = p")
            out.append("            self.current = .%s" % swift_state_name(resume))
            # Only a callback pause (HPE_PAUSED) is resumed and logged as
            # "pause"; llhttp's runner reports HPE_PAUSED_UPGRADE (22) as an error.
            if code == 21:
                out.append("            emit?(.pause(off: p))")
            else:
                out.append("            emit?(.error(off: p, code: %d, reason: %s))" % (code, swift_str(reason)))
            out.append("            return .error")
        else:
            out.append("            // UNCLASSIFIED STATE: %s" % name)
            out.append("            return .error")
    out.append("        }")
    out.append("    }")
    out.append("")

    out.append("    /// Port of llparse__match_sequence_{id,to_lower,to_lower_unsafe}.")
    out.append("    /// Returns 0=complete, 1=pause, 2=mismatch. Advances `p`.")
    out.append("    private func matchSeq(_ variant: String, p: inout Int, endp: Int, seq: [UInt8], seqLen: Int) -> Int {")
    out.append("        var idx = self.index")
    out.append("        var i = p")
    out.append("        while i < endp {")
    out.append("            var cur = Int(bytes[i])")
    out.append("            if variant == \"to_lower\" {")
    out.append("                if cur >= 65 && cur <= 90 { cur |= 0x20 }")
    out.append("            } else if variant == \"to_lower_unsafe\" {")
    out.append("                cur |= 0x20")
    out.append("            }")
    out.append("            if cur == Int(seq[idx]) {")
    out.append("                idx += 1")
    out.append("                if idx == seqLen {")
    out.append("                    self.index = 0")
    out.append("                    p = i")
    out.append("                    return 0")
    out.append("                }")
    out.append("            } else {")
    out.append("                self.index = 0")
    out.append("                p = i")
    out.append("                return 2")
    out.append("            }")
    out.append("            i += 1")
    out.append("        }")
    out.append("        self.index = idx")
    out.append("        p = i")
    out.append("        return 1")
    out.append("    }")
    out.append("")

    # Callbacks.
    out.append("    // Callbacks, ported from test/fixtures/extra.c. Each returns")
    out.append("    // 0 (ok), 21 (pause), or an error code, and emits via `emit`.")
    out.append("    private func cbMessageBegin(p: Int) -> Int { emit?(.messageBegin(off: p)); return 0 }")
    out.append("    private func cbMessageComplete(p: Int) -> Int { emit?(.messageComplete(off: p)); return 0 }")
    out.append("    private func cbReset(p: Int) -> Int { emit?(.reset(off: p)); return 0 }")
    out.append("    private func cbChunkComplete(p: Int) -> Int { emit?(.chunkComplete(off: p)); return 0 }")
    out.append("    private func cbUrlComplete(p: Int) -> Int { emit?(.urlComplete(off: p)); return 0 }")
    out.append("    private func cbMethodComplete(p: Int) -> Int { emit?(.methodComplete(off: p)); return 0 }")
    out.append("    private func cbProtocolComplete(p: Int) -> Int { emit?(.protocolComplete(off: p)); return 0 }")
    out.append("    private func cbVersionComplete(p: Int) -> Int { emit?(.versionComplete(off: p)); return 0 }")
    out.append("    private func cbStatusComplete(p: Int) -> Int { emit?(.statusComplete(off: p)); return 0 }")
    out.append("    private func cbHeaderFieldComplete(p: Int) -> Int { emit?(.headerFieldComplete(off: p)); return 0 }")
    out.append("    private func cbHeaderValueComplete(p: Int) -> Int { emit?(.headerValueComplete(off: p)); return 0 }")
    out.append("    private func cbChunkExtensionNameComplete(p: Int) -> Int { emit?(.chunkExtensionNameComplete(off: p)); return 0 }")
    out.append("    private func cbChunkExtensionValueComplete(p: Int) -> Int { emit?(.chunkExtensionValueComplete(off: p)); return 0 }")
    out.append("    private func cbHeadersComplete(p: Int) -> Int {")
    out.append("        if self.type == 1 {")
    out.append("            emit?(.headersComplete(off: p, kind: .request, method: self.method, status: 0, versionMajor: self.httpMajor, versionMinor: self.httpMinor, flags: self.flags, contentLength: self.contentLength))")
    out.append("        } else {")
    out.append("            emit?(.headersComplete(off: p, kind: .response, method: 0, status: self.statusCode, versionMajor: self.httpMajor, versionMinor: self.httpMinor, flags: self.flags, contentLength: self.contentLength))")
    out.append("        }")
    out.append("        if self.skipBody {")
    out.append("            emit?(.skipBody(off: p))")
    out.append("            return 1")
    out.append("        }")
    out.append("        return 0")
    out.append("    }")
    out.append("    private func cbChunkHeader(p: Int) -> Int { emit?(.chunkHeader(off: p, len: self.contentLength)); return 0 }")
    out.append("")

    out.append("    // Span callbacks: emit the span bytes, split at CR/LF exactly")
    out.append("    // like llparse__print_span (quoted runs, then cr/lf lines).")
    out.append("    private func spanEmit(_ name: String, _ start: Int, _ p: Int) {")
    out.append("        let span: Span")
    out.append("        switch name {")
    out.append("        case \"url\": span = .url")
    out.append("        case \"method\": span = .method")
    out.append("        case \"protocol\": span = .protocolName")
    out.append("        case \"version\": span = .version")
    out.append("        case \"status\": span = .status")
    out.append("        case \"header_field\": span = .headerField")
    out.append("        case \"header_value\": span = .headerValue")
    out.append("        case \"chunk_extension_name\": span = .chunkExtensionName")
    out.append("        case \"chunk_extension_value\": span = .chunkExtensionValue")
    out.append("        case \"body\": span = .body")
    out.append("        default: return")
    out.append("        }")
    # llparse's print_span logs an empty span as `len=0 span[name]=""`.
    out.append("        if start == p {")
    out.append("            emit?(.span(off: start, len: 0, span, .value, \"\"))")
    out.append("            return")
    out.append("        }")
    out.append("        var i = start")
    out.append("        while i < p {")
    out.append("            var cr = -1, lf = -1")
    out.append("            for j in i..<p {")
    out.append("                if bytes[j] == 0x0d && cr == -1 { cr = j }")
    out.append("                if bytes[j] == 0x0a && lf == -1 { lf = j }")
    out.append("            }")
    out.append("            var e = p")
    out.append("            if cr != -1 && lf != -1 { e = min(cr, lf) }")
    out.append("            else if cr != -1 { e = cr }")
    out.append("            else if lf != -1 { e = lf }")
    out.append("            let len = e - i")
    out.append("            if len != 0 || (cr == -1 && lf == -1) {")
    out.append("                let val = String(bytes: Array(bytes[i..<e]), encoding: .utf8) ?? \"\"")
    out.append("                emit?(.span(off: i, len: len, span, .value, val))")
    out.append("                i = e")
    out.append("            }")
    out.append("            if lf != -1 && lf == e {")
    out.append("                emit?(.span(off: i, len: 1, span, .lf, \"\"))")
    out.append("                i += 1")
    out.append("            } else if cr != -1 && cr == e {")
    out.append("                emit?(.span(off: i, len: 1, span, .cr, \"\"))")
    out.append("                i += 1")
    out.append("            }")
    out.append("            if i == p { break }")
    out.append("        }")
    out.append("    }")
    out.append("")
    out.append("    private func cbUrlSpan(start: Int, p: Int) -> Int { spanEmit(\"url\", start, p); return 0 }")
    out.append("    private func cbMethodSpan(start: Int, p: Int) -> Int { if self.type == 1 { spanEmit(\"method\", start, p) }; return 0 }")
    out.append("    private func cbProtocolSpan(start: Int, p: Int) -> Int { spanEmit(\"protocol\", start, p); return 0 }")
    out.append("    private func cbVersionSpan(start: Int, p: Int) -> Int { spanEmit(\"version\", start, p); return 0 }")
    out.append("    private func cbStatusSpan(start: Int, p: Int) -> Int { spanEmit(\"status\", start, p); return 0 }")
    out.append("    private func cbHeaderFieldSpan(start: Int, p: Int) -> Int { spanEmit(\"header_field\", start, p); return 0 }")
    out.append("    private func cbHeaderValueSpan(start: Int, p: Int) -> Int { spanEmit(\"header_value\", start, p); return 0 }")
    out.append("    private func cbChunkExtensionNameSpan(start: Int, p: Int) -> Int { spanEmit(\"chunk_extension_name\", start, p); return 0 }")
    out.append("    private func cbChunkExtensionValueSpan(start: Int, p: Int) -> Int { spanEmit(\"chunk_extension_value\", start, p); return 0 }")
    out.append("    private func cbBodySpan(start: Int, p: Int) -> Int { spanEmit(\"body\", start, p); return 0 }")
    out.append("")

    # Helper functions.
    out.append("    // Helper functions, ported from the generated C.")
    out.append("    private func hLoadMethod(p: Int) -> Int { self.method }")
    out.append("    private func hStoreMethod(p: Int, match: Int) -> Int { self.method = match; return 0 }")
    out.append("    private func hLoadHeaderState(p: Int) -> Int { self.headerState }")
    out.append("    private func hStoreHeaderState(p: Int, match: Int) -> Int { self.headerState = match; return 0 }")
    out.append("    private func hLoadHttpMajor(p: Int) -> Int { self.httpMajor }")
    out.append("    private func hStoreHttpMajor(p: Int, match: Int) -> Int { self.httpMajor = match; return 0 }")
    out.append("    private func hLoadHttpMinor(p: Int) -> Int { self.httpMinor }")
    out.append("    private func hStoreHttpMinor(p: Int, match: Int) -> Int { self.httpMinor = match; return 0 }")
    out.append("    private func hLoadType(p: Int) -> Int { self.type }")
    out.append("    private func hLoadInitialMessageCompleted(p: Int) -> Int { self.initialMessageCompleted }")
    out.append("    private func hStoreInitialMessageCompleted(p: Int, match: Int) -> Int { self.initialMessageCompleted = match; return 0 }")
    out.append("    private func hStoreUpgrade(p: Int, match: Int) -> Int { self.upgrade = match; return 0 }")
    out.append("    private func hStoreStatusCode(p: Int, match: Int) -> Int { self.statusCode = match; return 0 }")
    out.append("    private func hMulAddContentLength(p: Int, match: Int) -> Int {")
    out.append("        if self.contentLength > UInt64.max / 16 { return 1 }")
    out.append("        self.contentLength *= 16")
    out.append("        let m = UInt64(bitPattern: Int64(match))")
    out.append("        if match >= 0 { if self.contentLength > UInt64.max - m { return 1 } } else { if self.contentLength < m { return 1 } }")
    out.append("        self.contentLength = match >= 0 ? self.contentLength + m : self.contentLength - m")
    out.append("        return 0")
    out.append("    }")
    out.append("    private func hMulAddContentLength1(p: Int, match: Int) -> Int {")
    out.append("        if self.contentLength > UInt64.max / 10 { return 1 }")
    out.append("        self.contentLength *= 10")
    out.append("        let m = UInt64(bitPattern: Int64(match))")
    out.append("        if match >= 0 { if self.contentLength > UInt64.max - m { return 1 } } else { if self.contentLength < m { return 1 } }")
    out.append("        self.contentLength = match >= 0 ? self.contentLength + m : self.contentLength - m")
    out.append("        return 0")
    out.append("    }")
    out.append("    private func hMulAddStatusCode(p: Int, match: Int) -> Int {")
    out.append("        if self.statusCode > 0xffff / 10 { return 1 }")
    out.append("        self.statusCode *= 10")
    out.append("        if self.statusCode > 0xffff - match { return 1 }")
    out.append("        self.statusCode += match")
    out.append("        return 0")
    out.append("    }")
    out.append("    private func hUpdateContentLength(p: Int) -> Int { self.contentLength = 0; return 0 }")
    out.append("    private func hUpdateFinish(p: Int) -> Int { self.finish = 2; return 0 }")
    out.append("    private func hUpdateFinish1(p: Int) -> Int { self.finish = 0; return 0 }")
    out.append("    private func hUpdateFinish3(p: Int) -> Int { self.finish = 1; return 0 }")
    for name, bit in sorted(lenient_bits.items()):
        suffix = name[len("llhttp__internal__c_test_lenient_flags"):]
        out.append(f"    private func hTestLenientFlags{suffix}(p: Int) -> Int {{ (self.lenientFlags & {bit}) == {bit} ? 1 : 0 }}")
    out.append("    private func hTestFlags(p: Int) -> Int { (self.flags & 128) == 128 ? 1 : 0 }")
    out.append("    private func hTestFlags2(p: Int) -> Int { (self.flags & 32) == 32 ? 1 : 0 }")
    out.append("    private func hTestFlags3(p: Int) -> Int { (self.flags & 8) == 8 ? 1 : 0 }")
    out.append("    private func hTestFlags4(p: Int) -> Int { (self.flags & 512) == 512 ? 1 : 0 }")
    out.append("    private func hOrFlags1(p: Int) -> Int { self.flags |= 64; return 0 }")
    out.append("    private func hOrFlags5(p: Int) -> Int { self.flags |= 1; return 0 }")
    out.append("    private func hOrFlags6(p: Int) -> Int { self.flags |= 2; return 0 }")
    out.append("    private func hOrFlags7(p: Int) -> Int { self.flags |= 4; return 0 }")
    out.append("    private func hOrFlags8(p: Int) -> Int { self.flags |= 8; return 0 }")
    out.append("    private func hOrFlags29(p: Int) -> Int { self.flags |= 32; return 0 }")
    out.append("    private func hOrFlags30(p: Int) -> Int { self.flags |= 512; return 0 }")
    out.append("    private func hOrFlags32(p: Int) -> Int { self.flags |= 16; return 0 }")
    out.append("    private func hUpdateHeaderState(p: Int) -> Int { self.headerState = 1; return 0 }")
    out.append("    private func hUpdateHeaderState1(p: Int) -> Int { self.headerState = 0; return 0 }")
    out.append("    private func hUpdateHeaderState3(p: Int) -> Int { self.headerState = 6; return 0 }")
    out.append("    private func hUpdateHeaderState8(p: Int) -> Int { self.headerState = 5; return 0 }")
    out.append("    private func hUpdateHeaderState11(p: Int) -> Int { self.headerState = 7; return 0 }")
    out.append("    private func hUpdateHeaderState12(p: Int) -> Int { self.headerState = 8; return 0 }")
    out.append("    private func hUpdateHttpMajor(p: Int) -> Int { self.httpMajor = 0; return 0 }")
    out.append("    private func hUpdateHttpMinor(p: Int) -> Int { self.httpMinor = 9; return 0 }")
    out.append("    private func hUpdateInitialMessageCompleted(p: Int) -> Int { self.initialMessageCompleted = 1; return 0 }")
    out.append("    private func hUpdateStatusCode(p: Int) -> Int { self.statusCode = 0; return 0 }")
    out.append("    private func hUpdateType(p: Int) -> Int { self.type = 1; return 0 }")
    out.append("    private func hUpdateType1(p: Int) -> Int { self.type = 2; return 0 }")
    out.append("    private func hUpdateUpgrade(p: Int) -> Int { self.upgrade = 1; return 0 }")
    out.append("    private func hOrFlags(p: Int) -> Int { self.flags |= 128; return 0 }")
    out.append("    private func hAndFlags(p: Int) -> Int { self.flags &= -9; return 0 }")
    out.append("    private func hIsEqualUpgrade(p: Int) -> Int { self.upgrade == 1 ? 1 : 0 }")
    out.append("    private func hIsEqualContentLength(p: Int) -> Int { self.contentLength == 0 ? 1 : 0 }")
    out.append("    private func hIsEqualMethod(p: Int) -> Int { self.method == 5 ? 1 : 0 }")
    out.append("    private func hMessageNeedsEof() -> Int {")
    out.append("        if self.type == 1 { return 0 }")
    out.append("        if self.statusCode / 100 == 1 || self.statusCode == 204 || self.statusCode == 304 || (self.flags & 64) != 0 { return 0 }")
    out.append("        if (self.flags & 512) != 0 && (self.flags & 8) == 0 { return 1 }")
    out.append("        if (self.flags & 40) != 0 { return 0 }")
    out.append("        return 1")
    out.append("    }")
    out.append("    private func hShouldKeepAlive() -> Int {")
    out.append("        if self.httpMajor > 0 && self.httpMinor > 0 {")
    out.append("            if (self.flags & 2) != 0 { return 0 }")
    out.append("        } else {")
    out.append("            if (self.flags & 1) == 0 { return 0 }")
    out.append("        }")
    out.append("        return self.hMessageNeedsEof() == 0 ? 1 : 0")
    out.append("    }")
    out.append("    private func hBeforeHeadersComplete(p: Int) -> Int {")
    out.append("        if (self.flags & 16) != 0 && (self.flags & 4) != 0 {")
    out.append("            self.upgrade = (self.type == 1 || self.statusCode == 101) ? 1 : 0")
    out.append("        } else {")
    out.append("            self.upgrade = (self.method == 5) ? 1 : 0")
    out.append("        }")
    out.append("        return 0")
    out.append("    }")
    out.append("    private func hAfterHeadersComplete(p: Int) -> Int {")
    out.append("        let hasBody = (self.flags & 8) != 0 || self.contentLength > 0")
    out.append("        if (self.upgrade == 1 && (self.method == 5 || (self.flags & 64) != 0 || !hasBody)) || (self.type == 2 && self.statusCode == 101) { return 1 }")
    out.append("        if self.type == 2 && self.statusCode == 100 { return 0 }")
    out.append("        if (self.flags & 64) != 0 || (self.type == 2 && (self.statusCode == 102 || self.statusCode == 103 || self.statusCode == 204 || self.statusCode == 304)) { return 0 }")
    out.append("        if (self.flags & 8) != 0 { return 2 }")
    out.append("        if (self.flags & 512) != 0 {")
    out.append("            if self.type == 1 && (self.lenientFlags & 2) == 0 && (self.lenientFlags & 8) == 0 { return 5 }")
    out.append("            return 4")
    out.append("        }")
    out.append("        if (self.flags & 32) == 0 {")
    out.append("            if self.hMessageNeedsEof() == 0 { return 0 }")
    out.append("            return 4")
    out.append("        } else if self.contentLength == 0 {")
    out.append("            return 0")
    out.append("        } else {")
    out.append("            return 3")
    out.append("        }")
    out.append("    }")
    out.append("    private func hAfterMessageComplete(p: Int) -> Int {")
    out.append("        let keepAlive = self.hShouldKeepAlive()")
    out.append("        self.finish = 0")
    out.append("        self.flags = 0")
    out.append("        return keepAlive")
    out.append("    }")
    out.append("")

    out.append("    // Dispatch: map a C callback/helper name to its Swift result.")
    out.append("    private func invoke(_ fn: String, p: Int, match: Int) -> Int {")
    # llhttp's test fixture runs the callback (printing its event) and then
    # returns HPE_PAUSED in pause mode; the runner prints "pause" after it.
    out.append("        let r = invokeCallback(fn, p: p, match: match)")
    out.append("        if r == 0 && self.pauseCallback == fn { return 21 }")
    out.append("        return r")
    out.append("    }")
    out.append("    private func invokeCallback(_ fn: String, p: Int, match: Int) -> Int {")
    out.append("        switch fn {")
    out.append("        case \"llhttp__on_message_begin\": return cbMessageBegin(p: p)")
    out.append("        case \"llhttp__on_message_complete\": return cbMessageComplete(p: p)")
    out.append("        case \"llhttp__on_reset\": return cbReset(p: p)")
    out.append("        case \"llhttp__on_chunk_complete\": return cbChunkComplete(p: p)")
    out.append("        case \"llhttp__on_url_complete\": return cbUrlComplete(p: p)")
    out.append("        case \"llhttp__on_method_complete\": return cbMethodComplete(p: p)")
    out.append("        case \"llhttp__on_protocol_complete\": return cbProtocolComplete(p: p)")
    out.append("        case \"llhttp__on_version_complete\": return cbVersionComplete(p: p)")
    out.append("        case \"llhttp__on_status_complete\": return cbStatusComplete(p: p)")
    out.append("        case \"llhttp__on_header_field_complete\": return cbHeaderFieldComplete(p: p)")
    out.append("        case \"llhttp__on_header_value_complete\": return cbHeaderValueComplete(p: p)")
    out.append("        case \"llhttp__on_chunk_extension_name_complete\": return cbChunkExtensionNameComplete(p: p)")
    out.append("        case \"llhttp__on_chunk_extension_value_complete\": return cbChunkExtensionValueComplete(p: p)")
    out.append("        case \"llhttp__on_headers_complete\": return cbHeadersComplete(p: p)")
    out.append("        case \"llhttp__before_headers_complete\": return hBeforeHeadersComplete(p: p)")
    out.append("        case \"llhttp__after_headers_complete\": return hAfterHeadersComplete(p: p)")
    out.append("        case \"llhttp__after_message_complete\": return hAfterMessageComplete(p: p)")
    out.append("        case \"llhttp__on_chunk_header\": return cbChunkHeader(p: p)")
    out.append("        case \"llhttp__internal__c_load_method\": return hLoadMethod(p: p)")
    out.append("        case \"llhttp__internal__c_store_method\": return hStoreMethod(p: p, match: match)")
    out.append("        case \"llhttp__internal__c_load_header_state\": return hLoadHeaderState(p: p)")
    out.append("        case \"llhttp__internal__c_store_header_state\": return hStoreHeaderState(p: p, match: match)")
    out.append("        case \"llhttp__internal__c_load_http_major\": return hLoadHttpMajor(p: p)")
    out.append("        case \"llhttp__internal__c_store_http_major\": return hStoreHttpMajor(p: p, match: match)")
    out.append("        case \"llhttp__internal__c_load_http_minor\": return hLoadHttpMinor(p: p)")
    out.append("        case \"llhttp__internal__c_store_http_minor\": return hStoreHttpMinor(p: p, match: match)")
    out.append("        case \"llhttp__internal__c_load_type\": return hLoadType(p: p)")
    out.append("        case \"llhttp__internal__c_load_initial_message_completed\": return hLoadInitialMessageCompleted(p: p)")
    out.append("        case \"llhttp__internal__c_store_initial_message_completed\": return hStoreInitialMessageCompleted(p: p, match: match)")
    out.append("        case \"llhttp__internal__c_store_upgrade\": return hStoreUpgrade(p: p, match: match)")
    out.append("        case \"llhttp__internal__c_store_status_code\": return hStoreStatusCode(p: p, match: match)")
    out.append("        case \"llhttp__internal__c_mul_add_content_length\": return hMulAddContentLength(p: p, match: match)")
    out.append("        case \"llhttp__internal__c_mul_add_content_length_1\": return hMulAddContentLength1(p: p, match: match)")
    out.append("        case \"llhttp__internal__c_mul_add_status_code\": return hMulAddStatusCode(p: p, match: match)")
    out.append("        case \"llhttp__internal__c_update_content_length\": return hUpdateContentLength(p: p)")
    out.append("        case \"llhttp__internal__c_update_finish\": return hUpdateFinish(p: p)")
    out.append("        case \"llhttp__internal__c_update_finish_1\": return hUpdateFinish1(p: p)")
    out.append('        case "llhttp__internal__c_update_finish_3": return hUpdateFinish3(p: p)')
    for name, _bit in sorted(lenient_bits.items()):
        suffix = name[len("llhttp__internal__c_test_lenient_flags"):]
        out.append(f'        case "{name}": return hTestLenientFlags{suffix}(p: p)')
    out.append("        case \"llhttp__internal__c_test_flags\": return hTestFlags(p: p)")
    out.append("        case \"llhttp__internal__c_test_flags_2\": return hTestFlags2(p: p)")
    out.append("        case \"llhttp__internal__c_test_flags_3\": return hTestFlags3(p: p)")
    out.append("        case \"llhttp__internal__c_test_flags_4\": return hTestFlags4(p: p)")
    out.append("        case \"llhttp__internal__c_or_flags_1\": return hOrFlags1(p: p)")
    out.append("        case \"llhttp__internal__c_or_flags_5\": return hOrFlags5(p: p)")
    out.append("        case \"llhttp__internal__c_or_flags_6\": return hOrFlags6(p: p)")
    out.append("        case \"llhttp__internal__c_or_flags_7\": return hOrFlags7(p: p)")
    out.append("        case \"llhttp__internal__c_or_flags_8\": return hOrFlags8(p: p)")
    out.append("        case \"llhttp__internal__c_or_flags_29\": return hOrFlags29(p: p)")
    out.append("        case \"llhttp__internal__c_or_flags_30\": return hOrFlags30(p: p)")
    out.append("        case \"llhttp__internal__c_or_flags_32\": return hOrFlags32(p: p)")
    out.append("        case \"llhttp__internal__c_update_header_state\": return hUpdateHeaderState(p: p)")
    out.append("        case \"llhttp__internal__c_update_header_state_1\": return hUpdateHeaderState1(p: p)")
    out.append("        case \"llhttp__internal__c_update_header_state_3\": return hUpdateHeaderState3(p: p)")
    out.append("        case \"llhttp__internal__c_update_header_state_8\": return hUpdateHeaderState8(p: p)")
    out.append("        case \"llhttp__internal__c_update_header_state_11\": return hUpdateHeaderState11(p: p)")
    out.append("        case \"llhttp__internal__c_update_header_state_12\": return hUpdateHeaderState12(p: p)")
    out.append("        case \"llhttp__internal__c_update_http_major\": return hUpdateHttpMajor(p: p)")
    out.append("        case \"llhttp__internal__c_update_http_minor\": return hUpdateHttpMinor(p: p)")
    out.append("        case \"llhttp__internal__c_update_initial_message_completed\": return hUpdateInitialMessageCompleted(p: p)")
    out.append("        case \"llhttp__internal__c_update_status_code\": return hUpdateStatusCode(p: p)")
    out.append("        case \"llhttp__internal__c_update_type\": return hUpdateType(p: p)")
    out.append("        case \"llhttp__internal__c_update_type_1\": return hUpdateType1(p: p)")
    out.append("        case \"llhttp__internal__c_update_upgrade\": return hUpdateUpgrade(p: p)")
    out.append('        case "llhttp__internal__c_or_flags": return hOrFlags(p: p)')
    out.append("        case \"llhttp__internal__c_and_flags\": return hAndFlags(p: p)")
    out.append("        case \"llhttp__internal__c_is_equal_upgrade\": return hIsEqualUpgrade(p: p)")
    out.append("        case \"llhttp__internal__c_is_equal_content_length\": return hIsEqualContentLength(p: p)")
    out.append("        case \"llhttp__internal__c_is_equal_method\": return hIsEqualMethod(p: p)")
    out.append("        default: return 0")
    out.append("        }")
    out.append("    }")
    out.append("")

    out.append("    // Span callback dispatch (for span_end states).")
    out.append("    private func spanInvoke(_ cb: String, start: Int, p: Int) -> Int {")
    out.append("        switch cb {")
    out.append("        case \"llhttp__on_url\": return cbUrlSpan(start: start, p: p)")
    out.append("        case \"llhttp__on_method\": return cbMethodSpan(start: start, p: p)")
    out.append("        case \"llhttp__on_protocol\": return cbProtocolSpan(start: start, p: p)")
    out.append("        case \"llhttp__on_version\": return cbVersionSpan(start: start, p: p)")
    out.append("        case \"llhttp__on_status\": return cbStatusSpan(start: start, p: p)")
    out.append("        case \"llhttp__on_header_field\": return cbHeaderFieldSpan(start: start, p: p)")
    out.append("        case \"llhttp__on_header_value\": return cbHeaderValueSpan(start: start, p: p)")
    out.append("        case \"llhttp__on_chunk_extension_name\": return cbChunkExtensionNameSpan(start: start, p: p)")
    out.append("        case \"llhttp__on_chunk_extension_value\": return cbChunkExtensionValueSpan(start: start, p: p)")
    out.append("        case \"llhttp__on_body\": return cbBodySpan(start: start, p: p)")
    out.append("        default: return 0")
    out.append("        }")
    out.append("    }")
    out.append("}")
    out.append("")

    with open(out_path, "w") as f:
        f.write("\n".join(out))
    print("wrote %s (%d states, %d blobs, %d lookup tables, %d unknown)" % (out_path, len(states), len(blobs), len(tables), len(unknown)))
    if unknown:
        print("UNKNOWN STATES:")
        for u in unknown:
            print("  " + u)


if __name__ == "__main__":
    main()
