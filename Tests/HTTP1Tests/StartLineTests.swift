import XCTest
@testable import HTTP1

/// M1 unit tests for start-line parsing, keyed to RFC 9112 §2.3, §3 and §4.
final class StartLineTests: XCTestCase {
    private func req(_ s: String) -> [UInt8] { Array(s.utf8) }

    private func reqErr(_ r: Result<RequestLine, StartLineError>) -> StartLineError? {
        if case .failure(let e) = r { return e }
        return nil
    }
    private func stErr(_ r: Result<StatusLine, StartLineError>) -> StartLineError? {
        if case .failure(let e) = r { return e }
        return nil
    }

    // MARK: - RFC 9112 §3.1 request-line

    func test_9112_3_1_request_line_valid() {
        let r = StartLine.parseRequest(req("GET / HTTP/1.1\r\n"))
        guard case .success(let line) = r else {
            return XCTFail("expected success, got \(r)")
        }
        XCTAssertEqual(line.method, "GET")
        XCTAssertEqual(line.target, "/")
        XCTAssertEqual(line.versionMajor, 1)
        XCTAssertEqual(line.versionMinor, 1)
    }

    func test_9112_3_1_request_line_method_is_token() {
        // A method containing a non-token byte is rejected.
        XCTAssertEqual(reqErr(StartLine.parseRequest(req("GE T / HTTP/1.1\r\n"))), .badSeparator)
        XCTAssertEqual(reqErr(StartLine.parseRequest(req("GE(T / HTTP/1.1\r\n"))), .badMethod)
    }

    func test_9112_3_1_request_line_single_sp_separators() {
        // Double SP between parts is rejected (strict).
        XCTAssertEqual(reqErr(StartLine.parseRequest(req("GET  / HTTP/1.1\r\n"))), .badSeparator)
        XCTAssertEqual(reqErr(StartLine.parseRequest(req("GET /  HTTP/1.1\r\n"))), .badSeparator)
        // Leading SP is rejected.
        XCTAssertEqual(reqErr(StartLine.parseRequest(req(" GET / HTTP/1.1\r\n"))), .badSeparator)
    }

    func test_9112_3_1_request_line_requires_crlf() {
        XCTAssertEqual(reqErr(StartLine.parseRequest(req("GET / HTTP/1.1\n"))), .missingCRLF)
        XCTAssertEqual(reqErr(StartLine.parseRequest(req("GET / HTTP/1.1\r"))), .missingCRLF)
        XCTAssertEqual(reqErr(StartLine.parseRequest(req("GET / HTTP/1.1"))), .missingCRLF)
    }

    func test_9112_3_1_request_line_bare_cr_rejected() {
        XCTAssertEqual(reqErr(StartLine.parseRequest(req("GET / HTTP/1.1\rX\r\n"))), .missingCRLF)
    }

    // MARK: - RFC 9112 §2.3 HTTP-version

    func test_9112_2_3_version_case_sensitive() {
        XCTAssertEqual(reqErr(StartLine.parseRequest(req("GET / http/1.1\r\n"))), .badVersion)
        XCTAssertEqual(reqErr(StartLine.parseRequest(req("GET / HttP/1.1\r\n"))), .badVersion)
    }

    func test_9112_2_3_version_single_digit() {
        XCTAssertEqual(reqErr(StartLine.parseRequest(req("GET / HTTP/1.11\r\n"))), .badVersion)
        XCTAssertEqual(reqErr(StartLine.parseRequest(req("GET / HTTP/11.1\r\n"))), .badVersion)
        XCTAssertEqual(reqErr(StartLine.parseRequest(req("GET / HTTP/1.10\r\n"))), .badVersion)
    }

    func test_9112_2_3_version_major_must_be_one() {
        // This library handles HTTP/1.x only (decision 0002).
        XCTAssertEqual(reqErr(StartLine.parseRequest(req("GET / HTTP/2.0\r\n"))), .badVersion)
        XCTAssertEqual(reqErr(StartLine.parseRequest(req("GET / HTTP/0.9\r\n"))), .badVersion)
    }

    func test_9112_2_3_version_http_1_0_accepted() {
        let r = StartLine.parseRequest(req("GET / HTTP/1.0\r\n"))
        guard case .success(let line) = r else {
            return XCTFail("expected success, got \(r)")
        }
        XCTAssertEqual(line.versionMinor, 0)
    }

    // MARK: - RFC 9112 §3.2 request-target

    func test_9112_3_2_1_origin_form_valid() {
        // The strict parser accepts any printable byte (0x21–0x7E) in the
        // origin-form path/query/fragment, so non-pchar bytes like `"`, `|`,
        // `#` and incomplete pct-encodings are accepted (decision 0007).
        for t in [
            "/", "/a", "/a/b", "/a/b?c=d", "/a/b?c=d&e=f", "/a%20b", "/a/b:c@d",
            "/a\"b", "/a|b", "/a%2", "/a%2g",
            "/post_identity_body_world?q=search#hey",
            "/with_\"lovely\"_quotes?foo=\\\"bar\\\"",
            "/test.cgi?query=|",
            "/forums/1/topics/2375?page=1#posts-17408",
        ] {
            let r = StartLine.parseRequest(req("GET \(t) HTTP/1.1\r\n"))
            guard case .success(let line) = r else {
                return XCTFail("expected success for \(t), got \(r)")
            }
            XCTAssertEqual(line.target, t)
        }
    }

    func test_9112_3_2_1_origin_form_invalid() {
        // Empty target and targets containing SP break the request-line
        // split (4 parts), so the error is badSeparator.
        XCTAssertEqual(reqErr(StartLine.parseRequest(req("GET  HTTP/1.1\r\n"))), .badSeparator)
        XCTAssertEqual(reqErr(StartLine.parseRequest(req("GET /a b HTTP/1.1\r\n"))), .badSeparator)
        XCTAssertEqual(reqErr(StartLine.parseRequest(req("GET /a?b c HTTP/1.1\r\n"))), .badSeparator)
        // HTAB (0x09) is not a printable byte, so the strict parser rejects
        // it and target validation fails. (The other former cases — `"`, `|`,
        // incomplete pct-encoding — are now accepted, matching the parser;
        // see test_9112_3_2_1_origin_form_valid, decision 0007.)
        XCTAssertEqual(reqErr(StartLine.parseRequest(req("GET /a\tb HTTP/1.1\r\n"))), .badTarget)
    }

    func test_9112_3_2_2_absolute_form_valid() {
        for t in [
            "http://example.com/",
            "http://example.com/a.html",
            "https://example.com:8001/a?b=c",
            "http://user:pass@example.com/a",
            "http://[::1]/a",
            // Non-pchar bytes and incomplete pct-encodings are accepted in
            // the path, matching the strict parser (decision 0007).
            "http://example.com/a\"b",
            "http://example.com/a%2",
        ] {
            let r = StartLine.parseRequest(req("GET \(t) HTTP/1.1\r\n"))
            guard case .success(let line) = r else {
                return XCTFail("expected success for \(t), got \(r)")
            }
            XCTAssertEqual(line.target, t)
        }
    }

    func test_9112_3_2_2_absolute_form_invalid() {
        // A space in the target breaks the request-line split (4 parts),
        // so the error is badSeparator, not badTarget.
        XCTAssertEqual(reqErr(StartLine.parseRequest(req("GET http://example.com/a b HTTP/1.1\r\n"))), .badSeparator)
        XCTAssertEqual(reqErr(StartLine.parseRequest(req("GET ht tp://example.com HTTP/1.1\r\n"))), .badSeparator)
        // No `//` after the scheme: not a valid absolute-form.
        XCTAssertEqual(reqErr(StartLine.parseRequest(req("GET http:example.com HTTP/1.1\r\n"))), .badTarget)
        // A digit in the scheme is rejected (scheme is alpha-only).
        XCTAssertEqual(reqErr(StartLine.parseRequest(req("GET a1://b HTTP/1.1\r\n"))), .badTarget)
    }

    func test_9112_3_2_3_authority_form_connect_only() {
        // CONNECT with an authority-form target is valid.
        let ok = StartLine.parseRequest(req("CONNECT example.com:443 HTTP/1.1\r\n"))
        guard case .success(let line) = ok else {
            return XCTFail("expected success, got \(ok)")
        }
        XCTAssertEqual(line.target, "example.com:443")
        XCTAssertEqual(line.method, "CONNECT")
        // An authority-form target with a non-CONNECT method is rejected.
        XCTAssertEqual(reqErr(StartLine.parseRequest(req("GET example.com:443 HTTP/1.1\r\n"))), .badTarget)
    }

    func test_9112_3_2_3_authority_form_valid() {
        // The strict parser does not validate the port numerically or the
        // IPv4 octet range — it only checks the server byte set (decision
        // 0007). So a trailing colon, a non-numeric port, and an
        // out-of-range octet are all accepted.
        for t in [
            "example.com",
            "example.com:443",
            "example.com:",
            "example.com:44x",
            "1.2.3.4:80",
            "999.1.2.3:80",
            "[::1]",
            "[::1]:443",
        ] {
            let r = StartLine.parseRequest(req("CONNECT \(t) HTTP/1.1\r\n"))
            guard case .success(let line) = r else {
                return XCTFail("expected success for \(t), got \(r)")
            }
            XCTAssertEqual(line.target, t)
        }
    }

    func test_9112_3_2_3_authority_form_invalid() {
        // Bytes outside the urlServer set are rejected: `"`, `|`, `#`, HTAB.
        for t in ["a\"b:80", "a|b:80", "a#b:80", "a\tb:80"] {
            XCTAssertEqual(reqErr(StartLine.parseRequest(req("CONNECT \(t) HTTP/1.1\r\n"))), .badTarget,
                           "expected badTarget for \(t)")
        }
    }

    func test_9112_3_2_4_asterisk_form_any_method() {
        // The strict parser accepts asterisk-form for any method (decision
        // 0007), not just OPTIONS.
        for m in ["OPTIONS", "GET", "POST", "M-SEARCH"] {
            let r = StartLine.parseRequest(req("\(m) * HTTP/1.1\r\n"))
            guard case .success(let line) = r else {
                return XCTFail("expected success for \(m) *, got \(r)")
            }
            XCTAssertEqual(line.target, "*")
        }
    }

    func test_9112_3_2_no_whitespace_in_target() {
        // A space in the target breaks the request-line split (4 parts),
        // so the error is badSeparator.
        XCTAssertEqual(reqErr(StartLine.parseRequest(req("GET /a b HTTP/1.1\r\n"))), .badSeparator)
        // A HTAB in the target does not break the split (SP-only), but is
        // not a pchar, so target validation fails.
        XCTAssertEqual(reqErr(StartLine.parseRequest(req("GET /a\tb HTTP/1.1\r\n"))), .badTarget)
    }

    // MARK: - RFC 9112 §4 status-line

    func test_9112_4_status_line_valid() {
        let r = StartLine.parseStatus(req("HTTP/1.1 200 OK\r\n"))
        guard case .success(let line) = r else {
            return XCTFail("expected success, got \(r)")
        }
        XCTAssertEqual(line.versionMajor, 1)
        XCTAssertEqual(line.versionMinor, 1)
        XCTAssertEqual(line.code, 200)
        XCTAssertEqual(line.reason, "OK")
    }

    func test_9112_4_status_line_sp_required_without_reason() {
        // "A server MUST send the space that separates the status-code
        // from the reason-phrase even when the reason-phrase is absent."
        let r = StartLine.parseStatus(req("HTTP/1.1 200 \r\n"))
        guard case .success(let line) = r else {
            return XCTFail("expected success, got \(r)")
        }
        XCTAssertEqual(line.reason, "")
        // Without the SP it is rejected.
        XCTAssertEqual(stErr(StartLine.parseStatus(req("HTTP/1.1 200\r\n"))), .badSeparator)
    }

    func test_9112_4_status_code_three_digits() {
        XCTAssertEqual(stErr(StartLine.parseStatus(req("HTTP/1.1 20 OK\r\n"))), .badStatus)
        XCTAssertEqual(stErr(StartLine.parseStatus(req("HTTP/1.1 2000 OK\r\n"))), .badStatus)
        XCTAssertEqual(stErr(StartLine.parseStatus(req("HTTP/1.1 2O0 OK\r\n"))), .badStatus)
    }

    func test_9112_4_status_code_range() {
        // 100...599 are valid; 099 and 600 are not.
        for code in [100, 200, 301, 404, 500, 599] {
            let r = StartLine.parseStatus(req("HTTP/1.1 \(code) \r\n"))
            guard case .success(let line) = r else {
                return XCTFail("expected success for \(code), got \(r)")
            }
            XCTAssertEqual(line.code, code)
        }
        XCTAssertEqual(stErr(StartLine.parseStatus(req("HTTP/1.1 099 \r\n"))), .badStatus)
        XCTAssertEqual(stErr(StartLine.parseStatus(req("HTTP/1.1 600 \r\n"))), .badStatus)
    }

    func test_9112_4_reason_phrase_characters() {
        // reason-phrase = 1*( HTAB / SP / VCHAR / obs-text )
        let r = StartLine.parseStatus(req("HTTP/1.1 200 OK fine\r\n"))
        guard case .success(let line) = r else {
            return XCTFail("expected success, got \(r)")
        }
        XCTAssertEqual(line.reason, "OK fine")
        // obs-text (0x80-0xFF) is allowed.
        let obs = [UInt8]("HTTP/1.1 200 ".utf8) + [0xC3, 0xA9] + [0x0D, 0x0A]
        let r2 = StartLine.parseStatus(obs)
        guard case .success(let line2) = r2 else {
            return XCTFail("expected success for obs-text, got \(r2)")
        }
        XCTAssertEqual(line2.reason, "é")
        // CTL bytes (other than HTAB) are rejected.
        let ctl = [UInt8]("HTTP/1.1 200 ".utf8) + [0x01] + [0x0D, 0x0A]
        XCTAssertEqual(stErr(StartLine.parseStatus(ctl)), .badReason)
    }

    func test_9112_4_status_line_version_case_sensitive() {
        XCTAssertEqual(stErr(StartLine.parseStatus(req("http/1.1 200 OK\r\n"))), .badVersion)
    }

    func test_9112_4_status_line_requires_crlf() {
        XCTAssertEqual(stErr(StartLine.parseStatus(req("HTTP/1.1 200 OK\n"))), .missingCRLF)
        XCTAssertEqual(stErr(StartLine.parseStatus(req("HTTP/1.1 200 OK"))), .missingCRLF)
    }
}
