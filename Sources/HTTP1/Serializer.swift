import Foundation

/// Errors from the serializer. Every error is a message a strict parser
/// would reject; nothing is written.
public enum SerializeError: Error, Equatable {
    /// The method is not a token (RFC 9112 §3.1).
    case badMethod
    /// The request-target is not valid for the method (RFC 9112 §3.2).
    case badTarget
    /// The version is not HTTP/1.0 or HTTP/1.1 (RFC 9112 §2.3).
    case badVersion
    /// The status code is not in 100...599 (RFC 9112 §4).
    case badStatus
    /// The reason phrase contains a control byte (RFC 9112 §4).
    case badReason
    /// A header field-name is empty or not a token (RFC 9110 §5.1).
    case badFieldName
    /// A header field-value contains an invalid byte (RFC 9110 §5.5).
    case badFieldValue
    /// A framing header is duplicated (RFC 9112 §6).
    case duplicateFraming
    /// Content-Length is present but does not match the body length.
    case contentLengthMismatch
    /// Transfer-Encoding is present but not "chunked" (RFC 9112 §6.1).
    case unsupportedTransferEncoding
    /// Content-Length and Transfer-Encoding are both present (RFC 9112 §6).
    case conflictingFraming
}

/// The serializer: writes a `Message` back to bytes.
///
/// Framing is chosen from the body and any trailers:
/// - `Content-Length` when the body is known and no trailers are present;
/// - `Transfer-Encoding: chunked` when trailers are present (or the body
///   would be an empty message with no framing).
///
/// A caller-supplied Content-Length is validated against the body length and
/// then dropped in favour of the re-added framing. A caller-supplied
/// Transfer-Encoding must be exactly "chunked" and is dropped likewise.
/// Anything a strict parser would reject is refused with an error.
public enum Serializer {
    /// Serialize a message to its wire bytes.
    public static func serialize(_ message: Message) -> Result<[UInt8], SerializeError> {
        switch message.kind {
        case .request:
            guard let method = message.method, !method.isEmpty,
                  method.utf8.allSatisfy(Grammar.isTchar) else {
                return .failure(.badMethod)
            }
            guard let target = message.target, !target.isEmpty,
                  RequestTarget.validate(Array(target.utf8), method: method) else {
                return .failure(.badTarget)
            }
        case .response:
            guard let status = message.status, (100...599).contains(status) else {
                return .failure(.badStatus)
            }
            if let reason = message.reason, !reason.isEmpty {
                guard reason.utf8.allSatisfy({ !Grammar.isCTL($0) }) else {
                    return .failure(.badReason)
                }
            }
        }
        guard message.versionMajor == 1, message.versionMinor == 0 || message.versionMinor == 1 else {
            return .failure(.badVersion)
        }

        // Validate headers.
        for field in message.headers.all {
            guard !field.name.isEmpty, field.name.utf8.allSatisfy(Grammar.isTchar) else {
                return .failure(.badFieldName)
            }
            guard isValidFieldValue(field.value) else { return .failure(.badFieldValue) }
        }
        let trailers = message.trailers?.all ?? []
        for field in trailers {
            guard !field.name.isEmpty, field.name.utf8.allSatisfy(Grammar.isTchar) else {
                return .failure(.badFieldName)
            }
            guard isValidFieldValue(field.value) else { return .failure(.badFieldValue) }
        }

        // Framing validation. Mirror the LLMachine's strict rules:
        //  - duplicate Content-Length is an error (029);
        //  - Content-Length together with Transfer-Encoding is an error (030, 147);
        //  - an empty Transfer-Encoding value is an error (133, 254);
        //  - multiple Transfer-Encoding headers are allowed (156); the body is
        //    chunked when the last token of the last TE header is "chunked"
        //    (155, 156).
        let clValues = message.headers.all("content-length")
        let teValues = message.headers.all("transfer-encoding")
        if clValues.count > 1 {
            return .failure(.duplicateFraming)
        }
        if !clValues.isEmpty && !teValues.isEmpty {
            return .failure(.conflictingFraming)
        }
        for te in teValues where te.isEmpty {
            return .failure(.unsupportedTransferEncoding)
        }
        // Bodiless responses (1xx, 204, 304) carry no body; the strict parser
        // skips the body and ignores Content-Length (LLMachine
        // hAfterHeadersComplete). The serializer mirrors that: it accepts the
        // message and emits no body.
        let bodiless = message.kind == .response
            && (message.status! / 100 == 1
                || message.status! == 204
                || message.status! == 304)
        if let cl = clValues.first, !bodiless {
            guard let n = Int(cl), n == message.body.count else {
                return .failure(.contentLengthMismatch)
            }
        }
        // The body is chunked when the last token of the last Transfer-Encoding
        // header is "chunked" (LLMachine flag 8). Any other last token (e.g.
        // "identity") is not representable by this serializer.
        if let te = teValues.last {
            let tokens = te.lowercased().split(separator: ",").map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            guard let last = tokens.last, last == "chunked" else {
                return .failure(.unsupportedTransferEncoding)
            }
        }

        // Emit the start line.
        var out: [UInt8] = []
        switch message.kind {
        case .request:
            out += Array(message.method!.utf8)
            out.append(0x20)
            out += Array(message.target!.utf8)
            out += Array(" HTTP/\(message.versionMajor).\(message.versionMinor)\r\n".utf8)
        case .response:
            out += Array("HTTP/\(message.versionMajor).\(message.versionMinor) \(message.status!)".utf8)
            if let reason = message.reason, !reason.isEmpty {
                out.append(0x20)
                out += Array(reason.utf8)
            }
            out += Array("\r\n".utf8)
        }

        // Emit headers, dropping caller-supplied framing (re-added below).
        for field in message.headers.all {
            let lower = field.name.lowercased()
            if lower == "content-length" || lower == "transfer-encoding" { continue }
            out += Array(field.name.utf8)
            out.append(0x3A)
            out.append(0x20)
            out += Array(field.value.utf8)
            out += Array("\r\n".utf8)
        }

        // Body framing.
        if bodiless {
            // 1xx/204/304 carry no body; the strict parser skips it, so emit
            // no framing header and no body.
            out += Array("\r\n".utf8)
            return .success(out)
        }
        let useChunked = !trailers.isEmpty || teValues.first != nil
        if useChunked {
            out += Array("Transfer-Encoding: chunked\r\n".utf8)
            out += Array("\r\n".utf8)
            // The body in a single chunk; RFC 9112 §7.1 allows zero-length
            // chunks for empty bodies, and a single chunk is always valid.
            if !message.body.isEmpty {
                out += Array(String(format: "%X\r\n", message.body.count).utf8)
                out += message.body
                out += Array("\r\n".utf8)
            }
            out += Array("0\r\n".utf8)
            for field in trailers {
                out += Array(field.name.utf8)
                out.append(0x3A)
                out.append(0x20)
                out += Array(field.value.utf8)
                out += Array("\r\n".utf8)
            }
            out += Array("\r\n".utf8)
            return .success(out)
        } else {
            out += Array("Content-Length: \(message.body.count)\r\n".utf8)
            out += Array("\r\n".utf8)
            out += message.body
            return .success(out)
        }
    }

    private static func isValidFieldValue(_ value: String) -> Bool {
        for b in value.utf8 {
            if Grammar.isCTL(b) && b != 0x09 { return false }
            if b == 0x0D || b == 0x0A { return false }
        }
        return true
    }
}
