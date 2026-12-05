import XCTest
@testable import HTTP1

/// M1 unit tests for header-field parsing, keyed to RFC 9112 §5 and
/// RFC 9110 §5.
final class HeaderFieldTests: XCTestCase {
    private func hf(_ s: String) -> [UInt8] { Array(s.utf8) }

    private func hfErr(_ r: Result<Field, HeaderFieldError>) -> HeaderFieldError? {
        if case .failure(let e) = r { return e }
        return nil
    }

    // MARK: - RFC 9112 §5 field-line

    func test_9112_5_field_line_valid() {
        let r = HeaderField.parse(hf("Host: example.com\r\n"))
        guard case .success(let f) = r else {
            return XCTFail("expected success, got \(r)")
        }
        XCTAssertEqual(f.name, "Host")
        XCTAssertEqual(f.value, "example.com")
    }

    func test_9112_5_field_line_ows_trimmed() {
        // field-line = field-name ":" OWS field-value OWS (RFC 9112 §5).
        let r = HeaderField.parse(hf("Host:   example.com  \r\n"))
        guard case .success(let f) = r else {
            return XCTFail("expected success, got \(r)")
        }
        XCTAssertEqual(f.value, "example.com")
        // Leading OWS only.
        let r2 = HeaderField.parse(hf("Host:  \t example.com\r\n"))
        guard case .success(let f2) = r2 else {
            return XCTFail("expected success, got \(r2)")
        }
        XCTAssertEqual(f2.value, "example.com")
    }

    func test_9112_5_field_line_empty_value() {
        let r = HeaderField.parse(hf("X-Empty:\r\n"))
        guard case .success(let f) = r else {
            return XCTFail("expected success, got \(r)")
        }
        XCTAssertEqual(f.value, "")
    }

    func test_9112_5_1_no_whitespace_before_colon() {
        // "No whitespace is allowed between the field name and colon"
        // (RFC 9112 §5.1). A server MUST reject with 400.
        XCTAssertEqual(hfErr(HeaderField.parse(hf("Host : example.com\r\n"))), .whitespaceBeforeColon)
        XCTAssertEqual(hfErr(HeaderField.parse(hf("Host\t: example.com\r\n"))), .whitespaceBeforeColon)
    }

    func test_9112_5_field_line_requires_crlf() {
        XCTAssertEqual(hfErr(HeaderField.parse(hf("Host: example.com\n"))), .missingCRLF)
        XCTAssertEqual(hfErr(HeaderField.parse(hf("Host: example.com"))), .missingCRLF)
        XCTAssertEqual(hfErr(HeaderField.parse(hf("Host: example.com\rX\r\n"))), .bareCR)
    }

    // MARK: - RFC 9110 §5.1 field-name

    func test_9110_5_1_field_name_is_token() {
        // Valid token characters (RFC 9110 §5.6.2 tchar).
        let r = HeaderField.parse(hf("!#$%&'*+-.^_`|~09azAZ: v\r\n"))
        guard case .success(let f) = r else {
            return XCTFail("expected success, got \(r)")
        }
        XCTAssertEqual(f.name, "!#$%&'*+-.^_`|~09azAZ")
        // Invalid: a non-token byte in the name.
        // tchar excludes: ( ) ; = , / ? [ \ ] { } " < > : SP HTAB CTL
        XCTAssertEqual(hfErr(HeaderField.parse(hf("Ho st: v\r\n"))), .whitespaceBeforeColon)
        XCTAssertEqual(hfErr(HeaderField.parse(hf("Ho(st: v\r\n"))), .badName)
        XCTAssertEqual(hfErr(HeaderField.parse(hf("Ho)st: v\r\n"))), .badName)
        XCTAssertEqual(hfErr(HeaderField.parse(hf("Ho;st: v\r\n"))), .badName)
        XCTAssertEqual(hfErr(HeaderField.parse(hf("Ho=st: v\r\n"))), .badName)
        XCTAssertEqual(hfErr(HeaderField.parse(hf("Ho,st: v\r\n"))), .badName)
        XCTAssertEqual(hfErr(HeaderField.parse(hf("Ho/st: v\r\n"))), .badName)
        XCTAssertEqual(hfErr(HeaderField.parse(hf("Ho?st: v\r\n"))), .badName)
        XCTAssertEqual(hfErr(HeaderField.parse(hf("Ho[st: v\r\n"))), .badName)
        XCTAssertEqual(hfErr(HeaderField.parse(hf("Ho\\st: v\r\n"))), .badName)
        XCTAssertEqual(hfErr(HeaderField.parse(hf("Ho]st: v\r\n"))), .badName)
        XCTAssertEqual(hfErr(HeaderField.parse(hf("Ho{st: v\r\n"))), .badName)
        XCTAssertEqual(hfErr(HeaderField.parse(hf("Ho}st: v\r\n"))), .badName)
        XCTAssertEqual(hfErr(HeaderField.parse(hf("Ho\"st: v\r\n"))), .badName)
        XCTAssertEqual(hfErr(HeaderField.parse(hf("Ho<st: v\r\n"))), .badName)
        XCTAssertEqual(hfErr(HeaderField.parse(hf("Ho>st: v\r\n"))), .badName)
    }

    func test_9110_5_1_field_name_empty_rejected() {
        XCTAssertEqual(hfErr(HeaderField.parse(hf(": v\r\n"))), .badName)
        XCTAssertEqual(hfErr(HeaderField.parse(hf(":\r\n"))), .badName)
    }

    func test_9110_5_1_field_name_no_colon_rejected() {
        XCTAssertEqual(hfErr(HeaderField.parse(hf("Host example.com\r\n"))), .badName)
    }

    // MARK: - RFC 9110 §5.2 obs-fold

    func test_9110_5_2_obs_fold_rejected() {
        // obs-fold = CRLF SPHTAB (RFC 9110 §5.2). Strict mode rejects it.
        XCTAssertEqual(hfErr(HeaderField.parse(hf("Host: example.com\r\n continued\r\n"))), .obsFold)
        XCTAssertEqual(hfErr(HeaderField.parse(hf("Host: example.com\r\n\tcontinued\r\n"))), .obsFold)
    }

    // MARK: - RFC 9110 §5.5 field-value

    func test_9110_5_5_field_value_vchar_and_obs_text() {
        // field-vchar = VCHAR / obs-text (RFC 9110 §5.5).
        let r = HeaderField.parse(hf("X-Test: abc XYZ\r\n"))
        guard case .success(let f) = r else {
            return XCTFail("expected success, got \(r)")
        }
        XCTAssertEqual(f.value, "abc XYZ")
        // obs-text (0x80-0xFF) is allowed.
        let obs = [UInt8]("X-Test: ".utf8) + [0xC3, 0xA9] + [0x0D, 0x0A]
        let r2 = HeaderField.parse(obs)
        guard case .success(let f2) = r2 else {
            return XCTFail("expected success for obs-text, got \(r2)")
        }
        XCTAssertEqual(f2.value, "é")
    }

    func test_9110_5_5_field_value_no_ctl() {
        // CTL bytes (other than HTAB) are not allowed in a field-value.
        let ctl = [UInt8]("X-Test: ".utf8) + [0x01] + [0x0D, 0x0A]
        XCTAssertEqual(hfErr(HeaderField.parse(ctl)), .badValue)
        let del = [UInt8]("X-Test: ".utf8) + [0x7F] + [0x0D, 0x0A]
        XCTAssertEqual(hfErr(HeaderField.parse(del)), .badValue)
    }

    func test_9110_5_5_field_value_htab_allowed() {
        let r = HeaderField.parse(hf("X-Test: a\tb\r\n"))
        guard case .success(let f) = r else {
            return XCTFail("expected success, got \(r)")
        }
        XCTAssertEqual(f.value, "a\tb")
    }

    // MARK: - RFC 9110 §5.3 field order and duplicates

    func test_9110_5_3_fields_preserve_order_and_duplicates() {
        var fields = Fields()
        fields.append(name: "Set-Cookie", value: "a=1")
        fields.append(name: "Set-Cookie", value: "b=2")
        fields.append(name: "Host", value: "example.com")
        XCTAssertEqual(fields.all.count, 3)
        XCTAssertEqual(fields.all[0].name, "Set-Cookie")
        XCTAssertEqual(fields.all[1].name, "Set-Cookie")
        XCTAssertEqual(fields.all[2].name, "Host")
        // Case-insensitive lookup.
        XCTAssertEqual(fields.first("host"), "example.com")
        XCTAssertEqual(fields.all("set-cookie"), ["a=1", "b=2"])
        // Combined value: comma-joined in order (RFC 9110 §5.3).
        XCTAssertEqual(fields.combined("Set-Cookie"), "a=1,b=2")
        XCTAssertTrue(fields.contains("HOST"))
        XCTAssertFalse(fields.contains("X-Missing"))
    }
}
