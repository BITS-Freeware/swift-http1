import Foundation

/// Byte-level character classes from RFC 9110 §5.6 and RFC 9112 §3, plus
/// the URI character classes adopted from RFC 3986 (RFC 9110 §4.1).
///
/// These are the building blocks for the strict grammar checks. Every
/// function takes a single byte.
public enum Grammar {
    /// DIGIT (RFC 9110 §5.6.2, ABNF).
    public static func isDigit(_ b: UInt8) -> Bool { b >= 0x30 && b <= 0x39 }

    /// ALPHA (RFC 9110 §5.6.2, ABNF).
    public static func isAlpha(_ b: UInt8) -> Bool {
        (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A)
    }

    /// VCHAR (RFC 9110 §5.6.2, ABNF): %x21-7E.
    public static func isVchar(_ b: UInt8) -> Bool { b >= 0x21 && b <= 0x7E }

    /// tchar (RFC 9110 §5.6.2):
    ///   tchar = "!" / "#" / "$" / "%" / "&" / "'" / "*" / "+" / "-" / "."
    ///         / "^" / "_" / "`" / "|" / "~" / DIGIT / ALPHA
    public static func isTchar(_ b: UInt8) -> Bool {
        switch b {
        case 0x21, 0x23, 0x24, 0x25, 0x26, 0x27, 0x2A, 0x2B, 0x2D, 0x2E,
             0x5E, 0x5F, 0x60, 0x7C, 0x7E:
            return true
        default:
            return isDigit(b) || isAlpha(b)
        }
    }

    /// OWS (RFC 9110 §5.6.3): SP / HTAB.
    public static func isOWS(_ b: UInt8) -> Bool { b == 0x20 || b == 0x09 }

    /// obs-text (RFC 9110 §5.6.4): %x80-FF.
    public static func isObsText(_ b: UInt8) -> Bool { b >= 0x80 }

    /// A control character (RFC 9110 §2.2): %x00-08 / %x0A-1F / %x7F.
    /// HTAB (%x09) is not a CTL.
    public static func isCTL(_ b: UInt8) -> Bool {
        b <= 0x08 || (b >= 0x0A && b <= 0x1F) || b == 0x7F
    }

    /// A hexadecimal digit (ABNF HEXDIG).
    public static func isHex(_ b: UInt8) -> Bool {
        isDigit(b) || (b >= 0x41 && b <= 0x46) || (b >= 0x61 && b <= 0x66)
    }

    /// unreserved (RFC 3986 §2.3, adopted by RFC 9110 §4.1):
    ///   ALPHA / DIGIT / "-" / "." / "_" / "~"
    public static func isUnreserved(_ b: UInt8) -> Bool {
        isAlpha(b) || isDigit(b) || b == 0x2D || b == 0x2E || b == 0x5F || b == 0x7E
    }

    /// sub-delims (RFC 3986 §2.2, adopted by RFC 9110 §4.1):
    ///   "!" / "$" / "&" / "'" / "(" / ")" / "*" / "+" / "," / ";" / "="
    public static func isSubDelim(_ b: UInt8) -> Bool {
        switch b {
        case 0x21, 0x24, 0x26, 0x27, 0x28, 0x29, 0x2A, 0x2B, 0x2C, 0x3B, 0x3D:
            return true
        default:
            return false
        }
    }

    /// Whether `t[i]` starts a valid pct-encoded triplet (% HEXDIG HEXDIG).
    public static func isPctEncoded(_ t: [UInt8], at i: Int) -> Bool {
        guard t[i] == 0x25, i + 2 < t.count, isHex(t[i + 1]), isHex(t[i + 2]) else {
            return false
        }
        return true
    }
}
