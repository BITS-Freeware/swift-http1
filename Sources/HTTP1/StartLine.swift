import Foundation

/// A parsed request line (RFC 9112 §3.1–3.2).
public struct RequestLine: Equatable {
    public let method: String
    public let target: String
    public let versionMajor: Int
    public let versionMinor: Int
}

/// A parsed status line (RFC 9112 §4).
public struct StatusLine: Equatable {
    public let versionMajor: Int
    public let versionMinor: Int
    public let code: Int
    public let reason: String
}

/// Errors from start-line parsing.
public enum StartLineError: Error, Equatable {
    /// The line is not terminated by CRLF.
    case missingCRLF
    /// A CR not followed by LF (bare CR) inside the line.
    case bareCR
    /// The method is not a token (RFC 9112 §3.1).
    case badMethod
    /// The request-target is not valid for the method (RFC 9112 §3.2).
    case badTarget
    /// The HTTP-version is not `HTTP/1.0` or `HTTP/1.1` (RFC 9112 §2.3).
    case badVersion
    /// The status-code is not a 3-digit code in 100...599 (RFC 9112 §4).
    case badStatus
    /// The reason-phrase contains an invalid byte (RFC 9112 §4).
    case badReason
    /// A required single SP separator is missing or doubled.
    case badSeparator
}

/// Start-line parsing for request lines and status lines.
///
/// Each function takes the complete line including the trailing CRLF and
/// validates it strictly against RFC 9112. Lenient parsing (whitespace
/// delimiters, bare CR/LF) is not implemented here; it belongs to the
/// incremental parser in M2, behind the matching lenient options.
public enum StartLine {
    /// Parse a complete request line, including the trailing CRLF.
    ///
    /// `request-line = method SP request-target SP HTTP-version CRLF`
    /// (RFC 9112 §3.1, collected ABNF).
    public static func parseRequest(_ bytes: [UInt8]) -> Result<RequestLine, StartLineError> {
        guard let crlf = findCRLF(bytes) else {
            return .failure(.missingCRLF)
        }
        let line = Array(bytes[..<crlf])
        let parts = splitOnSingleSP(line)
        guard let parts, parts.count == 3 else {
            return .failure(.badSeparator)
        }
        let method = parts[0]
        let target = parts[1]
        let version = parts[2]

        guard !method.isEmpty, method.allSatisfy(Grammar.isTchar) else {
            return .failure(.badMethod)
        }
        guard let v = parseVersion(version) else {
            return .failure(.badVersion)
        }
        guard RequestTarget.validate(target, method: String(decoding: method, as: UTF8.self)) else {
            return .failure(.badTarget)
        }
        return .success(RequestLine(
            method: String(decoding: method, as: UTF8.self),
            target: String(decoding: target, as: UTF8.self),
            versionMajor: v.0,
            versionMinor: v.1
        ))
    }

    /// Parse a complete status line, including the trailing CRLF.
    ///
    /// `status-line = HTTP-version SP status-code SP [ reason-phrase ] CRLF`
    /// (RFC 9112 §4, collected ABNF). The SP after the status-code is
    /// required even when the reason-phrase is absent.
    public static func parseStatus(_ bytes: [UInt8]) -> Result<StatusLine, StartLineError> {
        guard let crlf = findCRLF(bytes) else {
            return .failure(.missingCRLF)
        }
        let line = Array(bytes[..<crlf])
        guard let sp1 = line.firstIndex(of: 0x20) else {
            return .failure(.badSeparator)
        }
        let version = Array(line[..<sp1])
        guard let v = parseVersion(version) else {
            return .failure(.badVersion)
        }
        var i = sp1 + 1
        guard i + 3 <= line.count else {
            return .failure(.badStatus)
        }
        let codeBytes = Array(line[i..<i + 3])
        guard codeBytes.allSatisfy(Grammar.isDigit) else {
            return .failure(.badStatus)
        }
        let code = Int(String(decoding: codeBytes, as: UTF8.self))!
        guard (100...599).contains(code) else {
            return .failure(.badStatus)
        }
        i += 3
        // The byte after the 3-digit code must be a SP. If it is another
        // digit, the code is longer than 3 digits (badStatus); if it is
        // missing or something else, the required SP is absent
        // (badSeparator). RFC 9112 §4: "A server MUST send the space that
        // separates the status-code from the reason-phrase even when the
        // reason-phrase is absent."
        if i < line.count {
            if Grammar.isDigit(line[i]) {
                return .failure(.badStatus)
            }
            guard line[i] == 0x20 else {
                return .failure(.badSeparator)
            }
        } else {
            return .failure(.badSeparator)
        }
        i += 1
        let reason = Array(line[i...])
        // reason-phrase = 1*( HTAB / SP / VCHAR / obs-text ) (RFC 9112 §4).
        // Empty is allowed (the optional reason-phrase).
        for b in reason {
            guard b == 0x09 || b == 0x20 || Grammar.isVchar(b) || Grammar.isObsText(b) else {
                return .failure(.badReason)
            }
        }
        return .success(StatusLine(
            versionMajor: v.0,
            versionMinor: v.1,
            code: code,
            reason: String(decoding: reason, as: UTF8.self)
        ))
    }

    /// Parse an HTTP-version: `HTTP-name "/" DIGIT "." DIGIT` (RFC 9112
    /// §2.3). HTTP-name is case-sensitive. This library only handles
    /// HTTP/1.x, so strict mode accepts only major version 1.
    public static func parseVersion(_ bytes: [UInt8]) -> (Int, Int)? {
        // "HTTP/" is 5 bytes; the full version is 8 bytes.
        guard bytes.count == 8,
              bytes[0] == 0x48, bytes[1] == 0x54, bytes[2] == 0x54,
              bytes[3] == 0x50, bytes[4] == 0x2F,
              Grammar.isDigit(bytes[5]), bytes[6] == 0x2E,
              Grammar.isDigit(bytes[7]) else {
            return nil
        }
        let major = Int(bytes[5] - 0x30)
        let minor = Int(bytes[7] - 0x30)
        guard major == 1 else { return nil }
        return (major, minor)
    }

    // MARK: - Helpers

    /// Find the index of the first CRLF in `bytes`. Returns nil if the
    /// line has a bare CR before the CRLF, or no CRLF at all.
    private static func findCRLF(_ bytes: [UInt8]) -> Int? {
        var i = 0
        while i < bytes.count {
            if bytes[i] == 0x0D {
                if i + 1 < bytes.count, bytes[i + 1] == 0x0A {
                    return i
                }
                return nil // bare CR
            }
            if bytes[i] == 0x0A {
                return nil // bare LF
            }
            i += 1
        }
        return nil
    }

    /// Split on single SP separators. Returns nil if there is a leading,
    /// trailing, or doubled SP.
    private static func splitOnSingleSP(_ line: [UInt8]) -> [[UInt8]]? {
        var parts: [[UInt8]] = []
        var cur: [UInt8] = []
        for b in line {
            if b == 0x20 {
                if cur.isEmpty { return nil }
                parts.append(cur)
                cur = []
            } else {
                cur.append(b)
            }
        }
        if cur.isEmpty { return nil }
        parts.append(cur)
        return parts
    }
}
