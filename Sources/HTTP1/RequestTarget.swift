import Foundation

/// Request-target validation (RFC 9112 §3.2).
///
/// The four forms:
/// - origin-form: `absolute-path [ "?" query ]` (RFC 9112 §3.2.1)
/// - absolute-form: `absolute-URI` (RFC 9112 §3.2.2)
/// - authority-form: `uri-host ":" port`, CONNECT only (RFC 9112 §3.2.3)
/// - asterisk-form: `"*"`, OPTIONS only (RFC 9112 §3.2.4)
///
/// No whitespace is allowed in the request-target (RFC 9112 §3.2).
public enum RequestTarget {
    /// Validate a request-target for the given method.
    public static func validate(_ t: [UInt8], method: String) -> Bool {
        guard !t.isEmpty else { return false }
        // No whitespace or control characters anywhere (RFC 9112 §3.2).
        for b in t where b == 0x20 || b == 0x09 || Grammar.isCTL(b) {
            return false
        }
        if t == [0x2A] {
            return method == "OPTIONS"
        }
        if method == "CONNECT" {
            return validateAuthorityForm(t)
        }
        if t[0] == 0x2F {
            return validateOriginForm(t)
        }
        return validateAbsoluteForm(t)
    }

    // MARK: - origin-form

    /// origin-form = absolute-path [ "?" query ] (RFC 9112 §3.2.1).
    ///
    /// absolute-path = 1*( "/" segment ) (RFC 9110 §4.1);
    /// segment = *( unreserved / pct-encoded / sub-delims / ":" / "@" )
    /// (RFC 3986 §3.3); query = *( pchar / "/" / "?" ) (RFC 3986 §3.4).
    private static func validateOriginForm(_ t: [UInt8]) -> Bool {
        guard t[0] == 0x2F else { return false }
        var i = 1
        var inQuery = false
        while i < t.count {
            let b = t[i]
            if b == 0x25 {
                guard Grammar.isPctEncoded(t, at: i) else { return false }
                i += 3
                continue
            }
            if b == 0x3F {
                inQuery = true
                i += 1
                continue
            }
            let ok = inQuery
                ? (isUnreserved(b) || isSubDelim(b) || b == 0x3A || b == 0x40 || b == 0x2F || b == 0x3F)
                : (isUnreserved(b) || isSubDelim(b) || b == 0x3A || b == 0x40 || b == 0x2F)
            guard ok else { return false }
            i += 1
        }
        return true
    }

    // MARK: - absolute-form

    /// absolute-form = absolute-URI (RFC 9112 §3.2.2).
    ///
    /// absolute-URI = scheme ":" hier-part [ "?" query ] (RFC 3986 §4.3).
    /// Strict mode accepts the forms used in practice:
    ///   scheme ":" "//" authority [ path-abempty ] [ "?" query ]
    ///   scheme ":" "/" path-absolute [ "?" query ]
    private static func validateAbsoluteForm(_ t: [UInt8]) -> Bool {
        var i = 0
        guard i < t.count, Grammar.isAlpha(t[i]) else { return false }
        i += 1
        while i < t.count {
            let b = t[i]
            if Grammar.isAlpha(b) || Grammar.isDigit(b) || b == 0x2B || b == 0x2D || b == 0x2E {
                i += 1
                continue
            }
            break
        }
        guard i < t.count, t[i] == 0x3A else { return false }
        i += 1
        guard i < t.count, t[i] == 0x2F else { return false }
        i += 1
        if i < t.count, t[i] == 0x2F {
            // "//" authority path-abempty
            i += 1
            // authority = [ userinfo "@" ] host [ ":" port ] (RFC 3986 §3.2)
            guard let end = authorityEnd(t, from: i) else { return false }
            i = end
            return validatePathAndQuery(t, from: i)
        }
        // "/" path-absolute
        return validatePathAndQuery(t, from: i)
    }

    // MARK: - authority-form

    /// authority-form = uri-host ":" port (RFC 9112 §3.2.3). The port is
    /// mandatory.
    private static func validateAuthorityForm(_ t: [UInt8]) -> Bool {
        // If the host is an IP-literal (starts with '['), the separator is
        // the first ':' after the ']'.
        if t[0] == 0x5B {
            guard let close = t.firstIndex(of: 0x5D) else { return false }
            for b in t[1..<close] where !(Grammar.isDigit(b) || Grammar.isAlpha(b) || b == 0x3A || b == 0x2E || b == 0x2D) {
                return false
            }
            var i = close + 1
            guard i < t.count, t[i] == 0x3A else { return false }
            i += 1
            guard i < t.count, t[i...].allSatisfy(Grammar.isDigit) else { return false }
            return true
        }
        guard let at = t.lastIndex(of: 0x40) else {
            return validateHostAndPort(t, portRequired: true)
        }
        // userinfo = *( unreserved / pct-encoded / sub-delims / ":" )
        for b in t[..<at] where !(Grammar.isUnreserved(b) || Grammar.isSubDelim(b) || b == 0x3A || b == 0x25) {
            return false
        }
        return validateHostAndPort(Array(t[(at + 1)...]), portRequired: true)
    }

    /// host [ ":" port ], where host is a reg-name or IPv4address
    /// (RFC 3986 §3.2.2). When `portRequired` is true, the port must be
    /// present (authority-form).
    private static func validateHostAndPort(_ h: [UInt8], portRequired: Bool) -> Bool {
        guard !h.isEmpty else { return false }
        if let colon = h.lastIndex(of: 0x3A) {
            let port = Array(h[(colon + 1)...])
            guard !port.isEmpty, port.allSatisfy(Grammar.isDigit) else { return false }
            return validateHost(Array(h[..<colon]))
        }
        guard !portRequired else { return false }
        return validateHost(h)
    }

    private static func validateHost(_ h: [UInt8]) -> Bool {
        guard !h.isEmpty else { return false }
        for b in h {
            guard Grammar.isUnreserved(b) || Grammar.isSubDelim(b) || b == 0x25 else {
                return false
            }
        }
        var i = 0
        while i < h.count {
            if h[i] == 0x25 {
                guard Grammar.isPctEncoded(h, at: i) else { return false }
                i += 3
            } else {
                i += 1
            }
        }
        // If the host is all digits and dots, it must be a valid
        // IPv4address (RFC 3986 §3.2.2): 1*3DIGIT 3*( "." 1*3DIGIT ).
        if h.allSatisfy({ Grammar.isDigit($0) || $0 == 0x2E }) {
            let octets = h.split(separator: 0x2E)
            guard octets.count == 4 else { return false }
            for o in octets {
                guard o.count >= 1, o.count <= 3 else { return false }
                guard let n = Int(String(decoding: o, as: UTF8.self)), n <= 255 else {
                    return false
                }
            }
        }
        return true
    }

    // MARK: - Shared helpers

    /// The index just past the authority in `t`, starting at `from`.
    private static func authorityEnd(_ t: [UInt8], from: Int) -> Int? {
        var i = from
        while i < t.count {
            let b = t[i]
            if b == 0x5B {
                guard let close = t[i...].firstIndex(of: 0x5D) else { return nil }
                i = close + 1
                continue
            }
            if b == 0x2F || b == 0x3F {
                return i
            }
            i += 1
        }
        return i
    }

    /// Validate a path-abempty / path-absolute and optional query, from
    /// `from` to the end of `t`.
    private static func validatePathAndQuery(_ t: [UInt8], from: Int) -> Bool {
        var i = from
        var inQuery = false
        while i < t.count {
            let b = t[i]
            if b == 0x25 {
                guard Grammar.isPctEncoded(t, at: i) else { return false }
                i += 3
                continue
            }
            if b == 0x3F {
                inQuery = true
                i += 1
                continue
            }
            let ok = inQuery
                ? (isUnreserved(b) || isSubDelim(b) || b == 0x3A || b == 0x40 || b == 0x2F || b == 0x3F)
                : (isUnreserved(b) || isSubDelim(b) || b == 0x3A || b == 0x40 || b == 0x2F)
            guard ok else { return false }
            i += 1
        }
        return true
    }

    // MARK: - URI character classes (RFC 3986, adopted by RFC 9110 §4.1)

    private static func isUnreserved(_ b: UInt8) -> Bool { Grammar.isUnreserved(b) }
    private static func isSubDelim(_ b: UInt8) -> Bool { Grammar.isSubDelim(b) }
}
