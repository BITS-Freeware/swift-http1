import XCTest
@testable import HTTP1

/// Request-smuggling patterns that strict mode must reject.
/// Each test asserts that the parser reports an error or a limit violation.
final class SmugglingTests: XCTestCase {
    private func strictEvents(_ input: String, type: ParserType = .request) -> ([Event], String?) {
        let p = MessageParser(type: type, options: .strict)
        let events = p.accept(Array(input.utf8))
        return (events, p.limitReason)
    }

    private func codeOf(_ events: [Event]) -> Int? {
        for e in events {
            if case .error(_, let code, _) = e { return code }
        }
        return nil
    }

    // RFC 9112 § 6.3 Formal validation: reject duplicate Content-Length.
    func testDuplicateContentLength() {
        let (events, limit) = strictEvents("POST / HTTP/1.1\r\nContent-Length: 5\r\nContent-Length: 6\r\n\r\n")
        XCTAssertNotNil(codeOf(events) ?? limit)
    }

    // CL and TE both present — strict must reject.
    func testContentLengthAndTransferEncoding() {
        let (events, limit) = strictEvents("POST / HTTP/1.1\r\nContent-Length: 5\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n0\r\n\r\n")
        XCTAssertNotNil(codeOf(events) ?? limit)
    }

    // Duplicate TE.
    func testDuplicateTransferEncoding() {
        let (events, limit) = strictEvents("POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\nTransfer-Encoding: gzip\r\n\r\n")
        XCTAssertNotNil(codeOf(events) ?? limit)
    }

    // TE followed by CL — same class.
    func testTransferEncodingThenContentLength() {
        let (events, limit) = strictEvents("POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\nContent-Length: 5\r\n\r\n5\r\nhello\r\n0\r\n\r\n")
        XCTAssertNotNil(codeOf(events) ?? limit)
    }

    // Obs-fold (header field continuation) is rejected by llhttp.
    func testObsFoldRejected() {
        let (events, limit) = strictEvents("POST / HTTP/1.1\r\nX: a\r\n b\r\n\r\n")
        XCTAssertNotNil(codeOf(events) ?? limit)
    }

    // Bare LF instead of CRLF — strict llhttp rejects.
    func testBareLfRejected() {
        let (events, limit) = strictEvents("POST / HTTP/1.1\nHost: x\r\n\r\n")
        XCTAssertNotNil(codeOf(events) ?? limit)
    }

    // Bare CR instead of CRLF.
    func testBareCrRejected() {
        let (events, limit) = strictEvents("POST / HTTP/1.1\rHost: x\r\r\n")
        XCTAssertNotNil(codeOf(events) ?? limit)
    }

    // Chunk-size overflow — a chunk size that doesn't fit in a machine word.
    func testChunkSizeOverflow() {
        let (events, limit) = strictEvents(
            "POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\nFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF\r\n"
        )
        XCTAssertNotNil(codeOf(events) ?? limit)
    }

    // Empty-target request line — strict rejects.
    func testEmptyRequestLine() {
        let (events, limit) = strictEvents("POST HTTP/1.1\r\n\r\n")
        XCTAssertNotNil(codeOf(events) ?? limit)
    }

    // Header with no colon.
    func testHeaderWithoutColon() {
        let (events, limit) = strictEvents("GET / HTTP/1.1\r\nBad\r\n\r\n")
        XCTAssertNotNil(codeOf(events) ?? limit)
    }

    // Start line beyond the strict limit.
    func testStartLineBeyondLimit() {
        let big = "GET /" + String(repeating: "a", count: 10000) + " HTTP/1.1\r\n\r\n"
        let (events, limit) = strictEvents(big)
        // Either strict llhttp rejects it (it should) or our limit kicks in.
        XCTAssertNotNil(codeOf(events) ?? limit)
    }

    // Too many headers — strict limit kicks in.
    func testTooManyHeaders() {
        var s = "GET / HTTP/1.1\r\n"
        for i in 0..<200 { s += "X-Header-\(i): v\r\n" }
        s += "\r\n"
        let (_, limit) = strictEvents(s)
        XCTAssertNotNil(limit)
    }

    private func assertRejected(_ input: String, type: ParserType = .request) {
        let (events, limit) = strictEvents(input, type: type)
        XCTAssertNotNil(codeOf(events) ?? limit, "expected rejection for: \(input)")
    }

    private func assertAccepted(_ input: String, type: ParserType = .request) {
        let (events, limit) = strictEvents(input, type: type)
        XCTAssertNil(codeOf(events) ?? limit, "expected acceptance for: \(input)")
    }

    // MARK: - Content-Length value smuggling

    // A sign in the Content-Length value is not a valid integer.
    func testContentLengthWithSign() {
        assertRejected("POST / HTTP/1.1\r\nContent-Length: +5\r\n\r\n")
        assertRejected("POST / HTTP/1.1\r\nContent-Length: -5\r\n\r\n")
    }

    // An inner space is not a valid Content-Length value.
    func testContentLengthWithInnerSpace() {
        assertRejected("POST / HTTP/1.1\r\nContent-Length: 1 0\r\n\r\n")
    }

    // A list is not a valid Content-Length value (and is a smuggling vector).
    func testContentLengthList() {
        assertRejected("POST / HTTP/1.1\r\nContent-Length: 10, 10\r\n\r\n")
    }

    // A plain integer is the only valid form.
    func testContentLengthPlainIntegerAccepted() {
        assertAccepted("POST / HTTP/1.1\r\nContent-Length: 5\r\n\r\nhello")
    }

    // MARK: - Transfer-Encoding value smuggling

    // An unknown token is not a valid Transfer-Encoding.
    func testTransferEncodingUnknownToken() {
        assertRejected("POST / HTTP/1.1\r\nTransfer-Encoding: xchunked\r\n\r\n")
    }

    // "chunked, identity" desynchronizes a naive parser that stops at the
    // first comma; strict rejects it.
    func testTransferEncodingChunkedIdentity() {
        assertRejected("POST / HTTP/1.1\r\nTransfer-Encoding: chunked, identity\r\n\r\n")
    }

    // "chunked" that is not last in the list is a smuggling vector; strict
    // rejects it.
    func testTransferEncodingChunkedNotLast() {
        assertRejected("POST / HTTP/1.1\r\nTransfer-Encoding: chunked, gzip\r\n\r\n")
    }

    // A space before the colon is not a valid field line.
    func testTransferEncodingSpaceBeforeColon() {
        assertRejected("POST / HTTP/1.1\r\nTransfer-Encoding : chunked\r\n\r\n")
    }

    // A tab before the colon is not a valid field line.
    func testTransferEncodingTabBeforeColon() {
        assertRejected("POST / HTTP/1.1\r\nTransfer-Encoding\t: chunked\r\n\r\n")
    }

    // Duplicated Transfer-Encoding headers are rejected.
    func testTransferEncodingDuplicatedHeaders() {
        assertRejected("POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\nTransfer-Encoding: chunked\r\n\r\n")
    }

    // MARK: - Valid Transfer-Encoding forms (must be accepted)

    // "identity, chunked" is a valid list with chunked last.
    func testTransferEncodingIdentityChunkedAccepted() {
        assertAccepted("POST / HTTP/1.1\r\nTransfer-Encoding: identity, chunked\r\n\r\n3\r\nabc\r\n0\r\n\r\n")
    }

    // OWS around the value (a leading tab) is allowed.
    func testTransferEncodingTabInValueAccepted() {
        assertAccepted("POST / HTTP/1.1\r\nTransfer-Encoding: \tchunked\r\n\r\n3\r\nabc\r\n0\r\n\r\n")
    }

    // A gzip then chunked list is valid (chunked last).
    func testTransferEncodingGzipChunkedAccepted() {
        assertAccepted("POST / HTTP/1.1\r\nTransfer-Encoding: gzip\r\nTransfer-Encoding: chunked\r\n\r\n3\r\nabc\r\n0\r\n\r\n")
    }
}
