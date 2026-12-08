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
}
