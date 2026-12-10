import Foundation

/// Request-target validation, aligned with the strict parser (LLMachine).
///
/// This mirrors the LLMachine's URL state machine exactly (decision 0007),
/// so the serializer accepts every target the strict parser accepts and
/// rejects every target it rejects.
///
/// The LLMachine has a method-dependent URL entry: `invokeIsEqualMethod`
/// routes CONNECT to `urlEntryConnect` → `urlServer` (the authority state
/// machine), and every other method to `urlEntryNormal` → `urlStart`.
///
///   - CONNECT: the whole target is validated as a server (authority-form).
///     `urlServer` accepts `*`, `/`, `:`, `@`, `?` and the server byte set,
///     so `example.com`, `a:b`, `a/b`, `a?b`, `a@b`, `*`, `/a` are all valid.
///   - other methods: `urlStart` routes `*` → asterisk-form, `/` →
///     origin-form, alpha → `urlSchema` (absolute-form, requires `://`).
///     An alpha-first target without `://` (authority-form) is rejected.
///
/// The per-state byte acceptance matches the LLMachine lookup tables
/// (`lookup_urlStart`, `lookup_urlSchema`, `lookup_urlPath`,
/// `lookup_urlQuery`, `lookup_urlFragment`, `lookup_urlServer`).
public enum RequestTarget {
    /// Validate a request-target for the given method.
    public static func validate(_ t: [UInt8], method: String) -> Bool {
        guard !t.isEmpty else { return false }
        // CONNECT enters urlServer directly (urlEntryConnect): the whole
        // target is the authority, validated by the server byte set.
        if method == "CONNECT" {
            return validateServer(t)
        }
        // All other methods enter urlStart (urlEntryNormal).
        switch t[0] {
        case 0x2A: // `*` → urlPath (asterisk-form), any method.
            return true
        case 0x2F: // `/` → urlPath (origin-form), any method.
            return validatePath(t, from: 0)
        default:
            if Grammar.isAlpha(t[0]) {
                // alpha → urlSchema (absolute-form), requires `://`.
                return validateAbsolute(t)
            }
            // Any other first byte is rejected by urlStart (error94).
            return false
        }
    }

    // MARK: - origin-form / asterisk-form (urlPath → urlQuery → urlFragment)

    /// urlPath: stay on 0x21–0x7E except `#` (0x23) and `?` (0x3F), which
    /// delimit into fragment/query; space (0x20) ends the URL; HTAB/FF
    /// and DEL/high bytes are errors.
    private static func validatePath(_ t: [UInt8], from: Int) -> Bool {
        var i = from
        while i < t.count {
            let b = t[i]
            if b == 0x23 { return validateFragment(t, from: i + 1) }
            if b == 0x3F { return validateQuery(t, from: i + 1) }
            if b == 0x20 { return true } // space ends the URL
            if b < 0x21 || b > 0x7E { return false }
            i += 1
        }
        return true
    }

    /// urlQuery: stay on 0x20–0x7E (including space); `?` (0x3F) delimits
    /// into fragment; CR/LF end the URL.
    private static func validateQuery(_ t: [UInt8], from: Int) -> Bool {
        var i = from
        while i < t.count {
            let b = t[i]
            if b == 0x3F { return validateFragment(t, from: i + 1) }
            if b < 0x20 || b > 0x7E { return false }
            i += 1
        }
        return true
    }

    /// urlFragment: stay on 0x20–0x7E (including space); CR/LF end the URL.
    private static func validateFragment(_ t: [UInt8], from: Int) -> Bool {
        var i = from
        while i < t.count {
            let b = t[i]
            if b < 0x20 || b > 0x7E { return false }
            i += 1
        }
        return true
    }

    // MARK: - absolute-form (urlSchema → urlSchemaDelim → urlServer)

    /// urlSchema: 1+ alpha, then `:` (urlSchemaDelim), then `//`
    /// (urlSchemaDelim1), then the server (authority) part.
    private static func validateAbsolute(_ t: [UInt8]) -> Bool {
        var i = 1
        while i < t.count, Grammar.isAlpha(t[i]) { i += 1 }
        guard i < t.count, t[i] == 0x3A else { return false } // `:`
        i += 1
        guard i < t.count, t[i] == 0x2F else { return false } // first `/`
        i += 1
        guard i < t.count, t[i] == 0x2F else { return false } // second `/`
        i += 1
        return validateServer(t, from: i)
    }

    // MARK: - authority-form (urlServer → urlServerWithAt → urlPath/Query)

    /// urlServer / urlServerWithAt: the host part. Stay on the server
    /// byte set; `/` (0x2F) delimits into path, `?` (0x3F) into query,
    /// `@` (0x40) into serverWithAt (userinfo). Rejected: `"`, `#`, `<`,
    /// `>`, backslash, backtick, DEL, high bytes.
    private static func validateServer(_ t: [UInt8], from: Int = 0) -> Bool {
        var i = from
        while i < t.count {
            let b = t[i]
            if b == 0x2F { return validatePath(t, from: i + 1) }
            if b == 0x3F { return validateQuery(t, from: i + 1) }
            if b == 0x40 { i += 1; continue } // userinfo `@`
            if !isServerByte(b) { return false }
            i += 1
        }
        return true
    }

    /// The urlServer stay set: `! $ % & ' ( ) * + , - . 0-9 : ; = A-Z [ ] _ a-z ~`.
    private static func isServerByte(_ b: UInt8) -> Bool {
        switch b {
        case 0x21, 0x24...0x3B, 0x3D, 0x41...0x5A, 0x5B, 0x5D, 0x5F, 0x61...0x7A, 0x7E:
            return true
        default:
            return false
        }
    }
}
