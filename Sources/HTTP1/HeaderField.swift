import Foundation

/// Errors from header-field parsing.
public enum HeaderFieldError: Error, Equatable {
    /// The line is not terminated by CRLF.
    case missingCRLF
    /// A CR not followed by LF (bare CR) inside the line.
    case bareCR
    /// The field-name is empty or not a token (RFC 9110 §5.1).
    case badName
    /// Whitespace between the field-name and the colon (RFC 9112 §5.1).
    /// A server MUST reject this with 400.
    case whitespaceBeforeColon
    /// An obsolete line folding (obs-fold) is present (RFC 9110 §5.2).
    /// Strict mode rejects it.
    case obsFold
    /// The field-value contains an invalid byte (RFC 9110 §5.5).
    case badValue
}

/// Header-field parsing (RFC 9112 §5, RFC 9110 §5).
///
/// `field-line = field-name ":" OWS field-value OWS CRLF`
/// (RFC 9112 §5, collected ABNF).
///
/// - `field-name = token` (RFC 9110 §5.1). No whitespace is allowed
///   between the field-name and the colon (RFC 9112 §5.1).
/// - `field-value = *( field-content / obs-fold )` (RFC 9110 §5.5).
///   `field-content = field-vchar [ 1*( SPHTAB / field-vchar ) field-vchar ]`
///   and `field-vchar = VCHAR / obs-text`.
/// - `obs-fold = CRLF SPHTAB` (RFC 9110 §5.2). Strict mode rejects it.
///
/// The parser takes the complete field line including the trailing CRLF
/// and returns the field with the leading and trailing OWS trimmed from
/// the value.
public enum HeaderField {
    /// Parse a complete header field line, including the trailing CRLF.
    public static func parse(_ bytes: [UInt8]) -> Result<Field, HeaderFieldError> {
        // Find the end of the line, detecting obs-fold along the way.
        var i = 0
        var end: Int? = nil
        while i < bytes.count {
            if bytes[i] == 0x0D {
                if i + 1 < bytes.count, bytes[i + 1] == 0x0A {
                    if i + 2 < bytes.count, bytes[i + 2] == 0x20 || bytes[i + 2] == 0x09 {
                        return .failure(.obsFold)
                    }
                    end = i
                    break
                }
                return .failure(.bareCR)
            }
            if bytes[i] == 0x0A {
                return .failure(.missingCRLF)
            }
            i += 1
        }
        guard let end else {
            return .failure(.missingCRLF)
        }
        let line = Array(bytes[..<end])

        // field-name ":" — the colon must be present and the name a token.
        guard let colon = line.firstIndex(of: 0x3A) else {
            return .failure(.badName)
        }
        let name = Array(line[..<colon])
        if name.isEmpty {
            return .failure(.badName)
        }
        for b in name where b == 0x20 || b == 0x09 {
            return .failure(.whitespaceBeforeColon)
        }
        guard name.allSatisfy(Grammar.isTchar) else {
            return .failure(.badName)
        }

        // OWS field-value OWS.
        var v = colon + 1
        while v < line.count, line[v] == 0x20 || line[v] == 0x09 {
            v += 1
        }
        var w = line.count
        while w > v, line[w - 1] == 0x20 || line[w - 1] == 0x09 {
            w -= 1
        }
        let value = Array(line[v..<w])
        for b in value where Grammar.isCTL(b) && b != 0x09 {
            return .failure(.badValue)
        }

        return .success(Field(
            name: String(decoding: name, as: UTF8.self),
            value: String(decoding: value, as: UTF8.self)
        ))
    }
}
